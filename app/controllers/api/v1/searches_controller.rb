# frozen_string_literal: true

module Api::V1
  class SearchesController < Api::V1::BaseController
    use_read_replica
    use_clickhouse if: :clickhouse_query?

    class UnsupportedSearchOperationError < StandardError; end
    class UnsupportedSearchTypeError < StandardError; end
    class EmptyQueryError < StandardError; end

    SEARCH_MIN_QUERY_SIZE = 3.freeze
    SEARCH_OPS            = %i[AND OR].freeze
    SEARCH_MODELS         = [
      'Entitlement',
      'RequestLog',
      'Product',
      'Policy',
      'License',
      'Machine',
      'User',
      'Release',
      'ReleasePackage',
      'ReleaseArtifact',
      'ReleaseArch',
      'ReleasePlatform',
      'Group',
    ].freeze
    SEARCH_MAPPING        = {
      'packages'  => 'ReleasePackage',
      'artifacts' => 'ReleaseArtifact',
      'arches'    => 'ReleaseArch',
      'platforms' => 'ReleasePlatform',
    }.freeze

    before_action :scope_to_current_account!
    before_action :require_active_subscription!
    before_action :authenticate_with_token!

    typed_params {
      format :jsonapi

      param :meta, type: :hash do
        param :type, type: :string
        param :op, type: :string, optional: true
        param :query, type: :hash, allow_non_scalars: true
      end
    }
    def search
      query, type = search_meta.fetch_values(:query, :type)
      op          = search_meta.fetch(:op) { :and }.to_s.upcase.to_sym
      model_name  = SEARCH_MAPPING.fetch(type.underscore.pluralize) { type.underscore.classify }

      raise EmptyQueryError if
        query.empty?

      raise UnsupportedSearchOperationError unless
        SEARCH_OPS.include?(op)

      raise UnsupportedSearchTypeError unless
        SEARCH_MODELS.include?(model_name)

      model = model_name.safe_constantize

      raise UnsupportedSearchTypeError if
        model.nil?

      raise UnsupportedSearchTypeError unless
        model < Accountable && model < Searchable

      authorize! model,
        with: SearchPolicy

      Keygen.logger.info { "[searches.search] account_id=#{current_account.id} search_type=#{type} search_query=#{query} search_op=#{op}" }

      scope          = model.for_account(current_account).search(query, op:, min_length: SEARCH_MIN_QUERY_SIZE)
      search_results = apply_pagination(authorized_scope(apply_scopes(scope)))
      authorize! search_results,
        to: :index?

      Keygen.logger.info { "[searches.search] account_id=#{current_account.id} search_results=#{search_results.count}" }

      render jsonapi: search_results
    rescue UnsupportedSearchOperationError
      render_bad_request(detail: "search operation '#{op}' is not supported", source: { pointer: "/meta/op" })
    rescue UnsupportedSearchTypeError
      render_bad_request(detail: "search type '#{type.camelize(:lower)}' is not supported", source: { pointer: "/meta/type" })
    rescue EmptyQueryError
      render_bad_request(detail: "search query is required", source: { pointer: "/meta/query" })
    rescue Searchable::UnsupportedFieldError => e
      render_bad_request(
        detail: "search query '#{e.field.to_s.camelize(:lower)}' is not supported for resource type '#{type.camelize(:lower)}'",
        source: { pointer: "/meta/query/#{e.field.to_s.camelize(:lower)}" },
      )
    rescue Searchable::InvalidTermError => e
      pointer = if e.key.present?
                  "/meta/query/#{e.field.to_s.camelize(:lower)}/#{e.key.to_s.camelize(:lower)}"
                else
                  "/meta/query/#{e.field.to_s.camelize(:lower)}"
                end

      render_bad_request(detail: e.message, source: { pointer: })
    end

    def clickhouse_query?
      type = params.dig(:meta, :type)

      type in 'request-log'
    end
  end
end
