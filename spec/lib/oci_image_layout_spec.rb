# frozen_string_literal: true

require 'rails_helper'
require 'spec_helper'

require 'minitar'

require_dependency Rails.root / 'lib' / 'oci_image_layout'

RSpec.describe OciImageLayout do
  let(:oci_index_type)   { 'application/vnd.oci.image.index.v1+json' }
  let(:docker_list_type) { 'application/vnd.docker.distribution.manifest.list.v2+json' }

  def parse(files)
    tar = StringIO.new.binmode

    Minitar::Writer.open(tar) do |writer|
      files.each do |name, data|
        writer.add_file_simple(name, mode: 0o644, data:)
      end
    end

    tar.rewind

    Minitar::Reader.open(tar) { OciImageLayout.parse(it) }
  end

  describe '.parse' do
    let(:layout) { { imageLayoutVersion: '1.0.0' }.to_json }

    context 'when index has a media type' do
      it 'should use media type' do
        index = { schemaVersion: 2, mediaType: docker_list_type, manifests: [] }.to_json
        image = parse('oci-layout' => layout, 'index.json' => index)

        expect(image.index.media_type).to eq docker_list_type
      end
    end

    context 'when index does not have a media type' do
      it 'should use default media type' do
        index = { schemaVersion: 2, manifests: [] }.to_json
        image = parse('oci-layout' => layout, 'index.json' => index)

        expect(image.index.media_type).to eq oci_index_type
      end
    end

    context 'when nested index does not have a media type' do
      it 'should use media type of descriptor' do
        nested = { schemaVersion: 2, manifests: [] }.to_json
        sha256 = Digest::SHA256.hexdigest(nested)
        index  = {
          schemaVersion: 2,
          mediaType: oci_index_type,
          manifests: [{ mediaType: docker_list_type, digest: "sha256:#{sha256}", size: nested.bytesize }],
        }.to_json

        image = parse('oci-layout' => layout, 'index.json' => index, "blobs/sha256/#{sha256}" => nested)

        expect(image.index.manifests).to match [
          an_instance_of(OciImageLayout::Index).and(have_attributes(media_type: docker_list_type)),
        ]
      end
    end
  end
end
