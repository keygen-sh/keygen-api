# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

require 'minitar'
require 'zlib'

describe ProcessHelmChartWorker do
  let(:account) { create(:account) }

  subject { described_class }

  before { Sidekiq::Testing.inline! }
  after  { Sidekiq::Testing.fake! }

  # pack a hash of file names and contents into a tar
  def tar(files)
    io = StringIO.new(''.b)

    Minitar::Writer.open(io) do |writer|
      files.each { |name, data| writer.add_file_simple(name, mode: 0o644, data: data.b) }
    end

    io.string
  end

  def tgz(files) = Zlib.gzip(tar(files))

  context 'when artifact is a valid chart' do
    let(:chart_tarball) { file_fixture('hello-1.2.3.tgz').open }

    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: chart_tarball }] } } }
    end

    %i[waiting uploaded failed].each do |status|
      context "when artifact is #{status}" do
        let(:artifact) { create(:artifact, :helm_chart, status, account:) }

        it 'should not change artifact status' do
          expect { subject.perform_async(artifact.id) }.to_not change { artifact.reload.status }
        end

        it 'should not store manifest' do
          expect { subject.perform_async(artifact.id) }.to not_change { artifact.reload.manifest }
        end

        it 'should not upload blobs' do
          expect { subject.perform_async(artifact.id) }.to_not upload
        end
      end
    end

    context 'when artifact is processing' do
      let(:artifact) { create(:artifact, :helm_chart, :processing, account:) }

      it 'should change artifact status' do
        expect { subject.perform_async(artifact.id) }.to change { artifact.reload.status }.to('UPLOADED')
      end

      it 'should emit succeeded event' do
        expect(BroadcastEventService).to receive(:call) { expect(it).to include(event: 'artifact.upload.succeeded') }.exactly(1).time

        subject.perform_async(artifact.id)
      end

      it 'should store manifest' do
        expect { subject.perform_async(artifact.id) }.to change { artifact.reload.manifests }

        expect(artifact.manifests).to satisfy { |manifests|
          manifests in [
            ReleaseManifest(content_path: 'blobs/sha256/ada5d41c604dc9528db5ba20f7b1f310a5501e9da9c2a3aa8146e2e885f0a306', content_digest: 'sha256:ada5d41c604dc9528db5ba20f7b1f310a5501e9da9c2a3aa8146e2e885f0a306', content_type: 'application/vnd.oci.image.manifest.v1+json', content_length: 409, content: String),
          ]
        }

        expect(JSON.parse(artifact.manifest.content)).to eq(
          'schemaVersion' => 2,
          'mediaType' => 'application/vnd.oci.image.manifest.v1+json',
          'config' => {
            'mediaType' => 'application/vnd.cncf.helm.config.v1+json',
            'digest' => 'sha256:99e24530de29e3452ac3a47dd1323fe5f8a8eb4af1dcc839f4bff56712cd5478',
            'size' => 126,
          },
          'layers' => [
            {
              'mediaType' => 'application/vnd.cncf.helm.chart.content.v1.tar+gzip',
              'digest' => 'sha256:ceb6772763d23bf9e168ed86f39be9c08412974d491485b9e6ee7d2b9fc1406e',
              'size' => 374,
            },
          ],
        )
      end

      it 'should store blobs' do
        expect { subject.perform_async(artifact.id) }.to change { artifact.reload.descriptors }

        expect(artifact.descriptors).to satisfy { |descriptors|
          descriptors in [
            ReleaseDescriptor(content_path: ^(artifact.filename),                                                        content_type: 'application/vnd.cncf.helm.chart.content.v1.tar+gzip', content_digest: 'sha256:ceb6772763d23bf9e168ed86f39be9c08412974d491485b9e6ee7d2b9fc1406e', content_length: 374),
            ReleaseDescriptor(content_path: 'blobs/sha256/99e24530de29e3452ac3a47dd1323fe5f8a8eb4af1dcc839f4bff56712cd5478', content_type: 'application/vnd.cncf.helm.config.v1+json',            content_digest: 'sha256:99e24530de29e3452ac3a47dd1323fe5f8a8eb4af1dcc839f4bff56712cd5478', content_length: 126),
            ReleaseDescriptor(content_path: 'blobs/sha256/ada5d41c604dc9528db5ba20f7b1f310a5501e9da9c2a3aa8146e2e885f0a306', content_type: 'application/vnd.oci.image.manifest.v1+json',          content_digest: 'sha256:ada5d41c604dc9528db5ba20f7b1f310a5501e9da9c2a3aa8146e2e885f0a306', content_length: 409),
          ]
        }
      end

      it 'should store chart as a layer without copying' do
        subject.perform_async(artifact.id)

        layer = artifact.descriptors.find_by!(content_type: 'application/vnd.cncf.helm.chart.content.v1.tar+gzip')

        expect(layer.key).to eq artifact.key
      end

      it 'should upload config and manifest' do
        expect { subject.perform_async(artifact.id) }.to upload(
          { key: %r{blobs/sha256/ada5d41c604dc9528db5ba20f7b1f310a5501e9da9c2a3aa8146e2e885f0a306}, content_type: 'application/vnd.oci.image.manifest.v1+json', content_length: 409 },
          { key: %r{blobs/sha256/99e24530de29e3452ac3a47dd1323fe5f8a8eb4af1dcc839f4bff56712cd5478}, content_type: 'application/vnd.cncf.helm.config.v1+json',   content_length: 126, body: '{"apiVersion":"v2","appVersion":"1.2.3","description":"A minimal chart","name":"hello","type":"application","version":"1.2.3"}' },
        )
      end

      it 'should not upload chart' do
        expect { subject.perform_async(artifact.id) }.to_not upload(
          { key: artifact.key },
        )
      end
    end
  end

  context 'when artifact is a generated chart' do
    let(:artifact) { create(:artifact, :helm_chart, :processing, account:) }
    let(:config)   {
      digest = JSON.parse(artifact.reload.manifest.content).dig('config', 'digest')

      JSON.parse(uploads.fetch(artifact.key_for("blobs/sha256/#{digest.delete_prefix('sha256:')}")))
    }
    let(:uploads) { {} }

    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: chart_tarball }] } } }

      allow_any_instance_of(Aws::S3::Client).to receive(:put_object) { |_, key:, body:, **| uploads[key] = body }
    end

    context 'when chart has a subchart' do
      let(:chart_tarball) {
        tgz(
          'hello/charts/world/Chart.yaml' => "name: world\nversion: 9.9.9\n",
          'hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n",
        )
      }

      it 'should use the top-level chart' do
        subject.perform_async(artifact.id)

        expect(artifact.reload.status).to eq 'UPLOADED'
        expect(config).to eq('name' => 'hello', 'version' => '1.2.3')
      end
    end

    context 'when chart only has a subchart' do
      let(:chart_tarball) { tgz('hello/charts/world/Chart.yaml' => "name: world\nversion: 9.9.9\n") }

      it 'should not process chart' do
        expect { subject.perform_async(artifact.id) }.to not_change { artifact.reload.manifest }

        expect(artifact.status).to eq 'FAILED'
      end
    end

    context 'when chart is downloaded in chunks' do
      let(:chart_tarball) {
        tgz(
          'hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n",
          'hello/noise' => Random.new(42).bytes(2.megabytes),
        )
      }

      it 'should digest the entire chart' do
        subject.perform_async(artifact.id)

        layer = artifact.descriptors.find_by!(content_path: artifact.filename)

        expect(layer.content_digest).to eq "sha256:#{Digest::SHA256.hexdigest(chart_tarball)}"
        expect(layer.content_length).to eq chart_tarball.bytesize
      end
    end

    # helm decodes the config into a struct mostly made up of strings, so numbers, dates, etc. must remain strings
    context 'when chart has ambiguous scalars' do
      let(:chart_tarball) {
        tgz('hello/Chart.yaml' => <<~YAML)
          name: hello
          version: 1.10
          appVersion: 2024-01-01
          description: :rocket:Héllo
          deprecated: Yes
          home:
          icon: ~
          keywords:
          - :symbol
          - 1,000
          - 2024-01-01T00:00:00Z
          annotations:
            quoted: "true"
        YAML
      }

      it 'should preserve scalars' do
        subject.perform_async(artifact.id)

        expect(artifact.reload.status).to eq 'UPLOADED'
        expect(config).to eq(
          'name' => 'hello',
          'version' => '1.10',
          'appVersion' => '2024-01-01',
          'description' => ':rocket:Héllo',
          'deprecated' => true,
          'home' => nil,
          'icon' => nil,
          'keywords' => [':symbol', '1,000', '2024-01-01T00:00:00Z'],
          'annotations' => { 'quoted' => 'true' },
        )
      end
    end
  end

  context 'when artifact is an invalid chart' do
    let(:artifact) { create(:artifact, :helm_chart, :processing, account:) }

    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: chart_tarball }] } } }
    end

    {
      'is noise'                        => -> { Random.new(42).bytes(1.megabyte) },
      'is empty'                        => -> { '' },
      'is not gzipped'                  => -> { tar('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n") },
      'has a truncated gzip'            => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n").byteslice(0, 40) },
      'has a truncated tar header'      => -> { Zlib.gzip(tar('hello/Chart.yaml' => 'name: hello').byteslice(0, 100)) },
      'has a truncated tar entry'       => -> { Zlib.gzip(tar('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n").byteslice(0, 520)) },
      'has a missing tar entry'         => -> { Zlib.gzip(tar('hello/Chart.yaml' => 'name: hello').byteslice(0, 512)) },
      'has a truncated tar long name'   => -> { Zlib.gzip(tar('././@LongLink' => 'x').tap { it.setbyte(156, 'L'.ord) }.byteslice(0, 512)) },
      'has an invalid tar size'         => -> { Zlib.gzip(tar('hello/Chart.yaml' => 'name: hello').tap { it[124, 4] = 'nope' }) },
      'is not a tar'                    => -> { Zlib.gzip('x' * 1.kilobyte) },
      'is an empty tar'                 => -> { tgz({}) },
      'has no chart'                    => -> { tgz('hello/values.yaml' => 'a: 1') },
      'has a chart at root'             => -> { tgz('Chart.yaml' => "name: hello\nversion: 1.2.3\n") },
      'has a symlinked chart'           => -> { Zlib.gzip(tar('hello/Chart.yaml' => '').tap { it.setbyte(156, '2'.ord) }) },
      'has a big chart'                 => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n" + '#' * 1.megabyte) },
      'has an empty chart'              => -> { tgz('hello/Chart.yaml' => '') },
      'has malformed yaml'              => -> { tgz('hello/Chart.yaml' => 'name: [') },
      'has malformed encoding'          => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: \xFF\n") },
      'has binary yaml'                 => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: !binary /w==\n") },
      'has a malformed yaml tag'        => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: !!float abc\n") },
      'has an empty yaml float'         => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: !!float ''\n") },
      'has a malformed yaml omap'       => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: !!omap [x]\n") },
      'has a yaml object'               => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: !ruby/object:Object {}\n") },
      'has a yaml alias'                => -> { tgz('hello/Chart.yaml' => "name: &a hello\nversion: 1.2.3\nhome: *a\n") },
      'has deeply nested yaml'          => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\nhome: #{'[' * 100_000}#{']' * 100_000}\n") },
      'has a yaml sequence'             => -> { tgz('hello/Chart.yaml' => "- name: hello\n- version: 1.2.3\n") },
      'has a yaml scalar'               => -> { tgz('hello/Chart.yaml' => 'hello') },
      'has a yaml string mapping'       => -> { tgz('hello/Chart.yaml' => "!str { str: hello }\n") },
      'has no name'                     => -> { tgz('hello/Chart.yaml' => 'version: 1.2.3') },
      'has no version'                  => -> { tgz('hello/Chart.yaml' => 'name: hello') },
      'has a blank name'                => -> { tgz('hello/Chart.yaml' => "name: ''\nversion: 1.2.3\n") },
      'has a null version'              => -> { tgz('hello/Chart.yaml' => "name: hello\nversion:\n") },
      'has a non-string name'           => -> { tgz('hello/Chart.yaml' => "name: [hello]\nversion: 1.2.3\n") },
      'has a non-string version'        => -> { tgz('hello/Chart.yaml' => "name: hello\nversion: { major: 1 }\n") },
    }.each do |description, tarball|
      context "when chart #{description}" do
        let(:chart_tarball) { instance_exec(&tarball) }

        it 'should not process chart' do
          expect(BroadcastEventService).to receive(:call) { expect(it).to include(event: 'artifact.upload.failed') }.exactly(1).time

          expect { subject.perform_async(artifact.id) }.to_not upload

          expect(artifact.reload.status).to eq 'FAILED'
          expect(artifact.manifests.count).to be 0
          expect(artifact.descriptors.count).to be 0
        end
      end
    end
  end

  # sidekiq requeues jobs that are interrupted by a shutdown
  context 'when processing is interrupted' do
    let(:artifact) { create(:artifact, :helm_chart, :processing, account:) }

    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: file_fixture('hello-1.2.3.tgz').read }] } } }
    end

    it 'should process chart when requeued' do
      interrupts = [nil, Interrupt] # interrupt the 2nd upload

      allow_any_instance_of(Aws::S3::Client).to receive(:put_object) { interrupts.shift&.then { raise it } }

      expect { subject.new.perform(artifact.id) }.to raise_error Interrupt

      expect(artifact.reload.status).to eq 'PROCESSING'
      expect(artifact.manifests.count).to be 0
      expect(artifact.descriptors.count).to be 0

      subject.new.perform(artifact.id)

      expect(artifact.reload.status).to eq 'UPLOADED'
      expect(artifact.manifests.count).to be 1
      expect(artifact.descriptors.count).to be 3
    end
  end

  context 'when artifact filename conflicts with a blob' do
    let(:config)   { '{"name":"hello","version":"1.2.3"}' }
    let(:filename) { "blobs/sha256/#{Digest::SHA256.hexdigest(config)}" }
    let(:artifact) { create(:artifact, :helm_chart, :processing, filename:, account:) }

    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n") }] } } }
    end

    it 'should not process chart' do
      expect { subject.perform_async(artifact.id) }.to_not upload

      expect(artifact.reload.status).to eq 'FAILED'
      expect(artifact.manifests.count).to be 0
      expect(artifact.descriptors.count).to be 0
    end
  end

  context 'when artifact has an unacceptable filesize' do
    before do
      Aws.config = { s3: { stub_responses: { get_object: [{ body: file_fixture('hello-1.2.3.tgz').open }] } } }
    end

    [1.byte, 1.gigabyte].each do |filesize|
      context "when filesize is #{filesize.to_i}" do
        let(:artifact) { create(:artifact, :helm_chart, :processing, filesize:, account:) }

        it 'should not process chart' do
          expect { subject.perform_async(artifact.id) }.to not_change { artifact.reload.manifest }

          expect(artifact.descriptors.count).to be 0
          expect(artifact.status).to eq 'FAILED'
        end
      end
    end
  end

  context 'when artifact filesize is inaccurate' do
    let(:artifact)      { create(:artifact, :helm_chart, :processing, filesize: 1.kilobyte, account:) }
    let(:chart_tarball) { tgz('hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n") + Random.new(42).bytes(1.megabyte) }

    before do
      stub_const("#{described_class}::MAX_TARBALL_SIZE", 512.kilobytes)

      Aws.config = { s3: { stub_responses: { get_object: [{ body: chart_tarball }] } } }
    end

    it 'should not process chart' do
      expect { subject.perform_async(artifact.id) }.to not_change { artifact.reload.manifest }

      expect(artifact.descriptors.count).to be 0
      expect(artifact.status).to eq 'FAILED'
    end
  end

  context 'when artifact is a gzip bomb' do
    let(:artifact) { create(:artifact, :helm_chart, :processing, account:) }
    let(:bomb)     {
      tgz(
        'hello/zeros' => "\0" * 2.megabytes,
        'hello/Chart.yaml' => "name: hello\nversion: 1.2.3\n",
      )
    }

    before do
      stub_const("#{described_class}::MAX_UNPACKED_SIZE", 1.megabyte)

      Aws.config = { s3: { stub_responses: { get_object: [{ body: bomb }] } } }
    end

    it 'should not process chart' do
      expect { subject.perform_async(artifact.id) }.to not_change { artifact.reload.manifest }

      expect(artifact.status).to eq 'FAILED'
    end
  end
end
