# frozen_string_literal: true

require 'minitar'
require 'zlib'

# see: https://helm.sh/docs/topics/registries/#helm-chart-manifest
class ProcessHelmChartWorker < BaseWorker
  MIN_TARBALL_SIZE  = 28.bytes      # to avoid processing empty or invalid gz tarballs
  MAX_TARBALL_SIZE  = 100.megabytes # to avoid downloading large tarballs
  MAX_UNPACKED_SIZE = 100.megabytes # to avoid gzip bombs (same limit as helm)
  MAX_METADATA_SIZE = 1.megabyte    # to avoid storing large configs
  CHUNK_SIZE        = 1.megabyte

  CONFIG_MEDIA_TYPE   = 'application/vnd.cncf.helm.config.v1+json'
  LAYER_MEDIA_TYPE    = 'application/vnd.cncf.helm.chart.content.v1.tar+gzip'
  MANIFEST_MEDIA_TYPE = 'application/vnd.oci.image.manifest.v1+json'

  sidekiq_options queue: :critical,
                  retry: false

  def perform(artifact_id)
    artifact = ReleaseArtifact.find(artifact_id)
    return unless
      artifact.processing?

    # sanity check the chart tarball
    unless artifact.content_length.in?(MIN_TARBALL_SIZE..MAX_TARBALL_SIZE)
      raise ChartNotAcceptableError, 'unacceptable filesize'
    end

    # keep track of the chart's actual digest and size
    layer_digest = Digest::SHA256.new
    layer_size   = 0

    # download the chart tarball in chunks to reduce memory footprint
    client = artifact.client
    enum   = Enumerator.new do |yielder|
      client.get_object(bucket: artifact.bucket, key: artifact.key) do |chunk|
        layer_digest << chunk
        layer_size   += chunk.bytesize

        yielder << chunk
      end
    end

    # wrap the enumerator to provide an IO-like interface
    tgz = EnumeratorIO.new(enum)

    # gunzip the chart tarball
    tar = gunzip(tgz)

    # keep a ref to the config
    config = nil

    # unpack the chart tarball
    unpack tar do |archive|
      # NOTE: helm prefixes everything in the archive with the chart's name, and
      #       subcharts also have a Chart.yaml e.g. foo/charts/bar/Chart.yaml
      entry = archive.find { it.full_name.match?(%r{\A[^/]+/Chart\.yaml\z}) }

      raise ChartNotAcceptableError, 'metadata at Chart.yaml must exist' if
        entry.nil?

      raise ChartNotAcceptableError, 'metadata must be a Chart.yaml file' unless
        entry.file?

      raise ChartNotAcceptableError, 'metadata is too big' if
        entry.size > MAX_METADATA_SIZE

      # parse/validate and convert the metadata
      config = parse(entry.read.to_s) # nil when empty
    end

    tar.close

    # download the rest of the chart tarball so that its digest is complete
    while tgz.read(CHUNK_SIZE)
      raise ChartNotAcceptableError, 'chart is too big' if
        layer_size > MAX_TARBALL_SIZE
    end

    # generate a deterministic manifest for the chart
    manifest = {
      schemaVersion: 2,
      mediaType: MANIFEST_MEDIA_TYPE,
      config: { mediaType: CONFIG_MEDIA_TYPE, digest: digest(config), size: config.bytesize },
      layers: [
        { mediaType: LAYER_MEDIA_TYPE, digest: "sha256:#{layer_digest.hexdigest}", size: layer_size },
      ],
    }.to_json

    blobs = { CONFIG_MEDIA_TYPE => config, MANIFEST_MEDIA_TYPE => manifest }

    # make sure we don't overwrite the chart
    raise ChartNotAcceptableError, 'filename is reserved' if
      blobs.values.any? { blob_path(it) == artifact.filename }

    # NOTE: sidekiq will requeue the job if it's interrupted, so we upload the blobs first
    #       and then store everything at once so that it's safe to rerun
    blobs.each do |content_type, content|
      client.put_object(
        bucket: artifact.bucket,
        key: artifact.key_for(blob_path(content)),
        content_length: content.bytesize,
        content_type:,
        body: content,
      )
    end

    artifact.transaction do
      # store manifest for reference without hitting storage provider
      ReleaseManifest.create!(
        account_id: artifact.account_id,
        environment_id: artifact.environment_id,
        release_id: artifact.release_id,
        release_artifact_id: artifact.id,
        content_type: MANIFEST_MEDIA_TYPE,
        content_digest: digest(manifest),
        content_length: manifest.bytesize,
        content_path: blob_path(manifest),
        content: manifest,
      )

      # the chart is already uploaded so its descriptor points to the artifact
      ReleaseDescriptor.create!(
        account_id: artifact.account_id,
        environment_id: artifact.environment_id,
        release_id: artifact.release_id,
        release_artifact_id: artifact.id,
        content_type: LAYER_MEDIA_TYPE,
        content_digest: "sha256:#{layer_digest.hexdigest}",
        content_length: layer_size,
        content_path: artifact.filename,
      )

      # store blobs as a descriptor pointing to the storage provider
      blobs.each do |content_type, content|
        ReleaseDescriptor.create!(
          account_id: artifact.account_id,
          environment_id: artifact.environment_id,
          release_id: artifact.release_id,
          release_artifact_id: artifact.id,
          content_type:,
          content_digest: digest(content),
          content_length: content.bytesize,
          content_path: blob_path(content),
        )
      end

      artifact.update!(status: 'UPLOADED')
    end

    BroadcastEventService.call(
      event: 'artifact.upload.succeeded',
      account: artifact.account,
      resource: artifact,
    )
  rescue ChartNotAcceptableError,
         ActiveRecord::RecordInvalid,
         Zlib::Error,
         Minitar::UnexpectedEOF,
         Minitar::Error,
         IOError => e
    Keygen.logger.warn { "[workers.process-helm-chart-worker] Error: #{e.class.name} - #{e.message}" }

    artifact.update!(status: 'FAILED')

    BroadcastEventService.call(
      event: 'artifact.upload.failed',
      account: artifact.account,
      resource: artifact,
    )
  end

  private

  def digest(content)    = "sha256:#{Digest::SHA256.hexdigest(content)}"
  def blob_path(content) = "blobs/sha256/#{Digest::SHA256.hexdigest(content)}"

  def gunzip(io) = BoundedReader.new(Zlib::GzipReader.new(io), limit: MAX_UNPACKED_SIZE)
  def unpack(io, &)
    Minitar::Reader.open(io, &)
  rescue ArgumentError => e
    case e.message
    when /is not a valid octal string/ # octal encoding error
      raise ChartNotAcceptableError, e.message
    else
      raise e
    end
  end

  def parse(content)
    parser = YAML::Parser.new(MetadataBuilder.new)
    parser.parse(content)

    metadata = YAML.safe_load(parser.handler.root.to_yaml)

    raise ChartNotAcceptableError, 'metadata must be a mapping' unless
      metadata.is_a?(Hash)

    raise ChartNotAcceptableError, 'metadata must have a name and version' unless
      metadata.values_at('name', 'version').all? { it.is_a?(String) && it.present? }

    metadata.to_json
  rescue RuntimeError, # psych errors are also runtime errors
         ArgumentError,
         EncodingError,
         JSON::JSONError => e
    raise ChartNotAcceptableError, e.message
  end

  # NOTE: helm expects everything except booleans to be a string, but ruby is more liberal
  #       than helm when resolving plain scalars, e.g. 2024-01-01 is a date, :foo is
  #       a symbol, and 1,000 is an integer, so we quote them to keep them as-is. we
  #       also reject explicit tags since psych can raise all sorts of errors for them.
  class MetadataBuilder < YAML::TreeBuilder
    MAX_DEPTH = 64 # to avoid stack overflows
    LITERALS  = /\A(|~|null|true|false|yes|no|on|off)\z/i

    def initialize
      super

      @depth = 0
    end

    def start_mapping(anchor, tag, ...)  = nest(tag) { super(anchor, tag, ...) }
    def end_mapping(...)                 = super.tap { @depth -= 1 }
    def start_sequence(anchor, tag, ...) = nest(tag) { super(anchor, tag, ...) }
    def end_sequence(...)                = super.tap { @depth -= 1 }

    def scalar(value, anchor, tag, plain, quoted, style)
      reject(tag)

      return super unless plain && !value.match?(LITERALS)

      super(value, anchor, tag, false, true, YAML::Nodes::Scalar::DOUBLE_QUOTED)
    end

    private

    def reject(tag)
      raise ChartNotAcceptableError, 'metadata must not have tags' unless
        tag.nil?
    end

    def nest(tag)
      reject(tag)

      raise ChartNotAcceptableError, 'metadata is too deep' if
        (@depth += 1) > MAX_DEPTH

      yield
    end
  end

  # reads from an IO until a limit is reached
  class BoundedReader
    def initialize(io, limit:)
      @io        = io
      @remaining = limit
    end

    def eof?  = @io.eof?
    def close = @io.close
    def read(length)
      raise ChartNotAcceptableError, 'chart is too big' if
        length > @remaining

      data = @io.read(length)

      raise ChartNotAcceptableError, 'unexpected end of chart' if
        data.nil? || data.bytesize < length

      @remaining -= length

      data
    end
  end

  class ChartNotAcceptableError < StandardError
    def backtrace = nil # silence backtrace
  end
end
