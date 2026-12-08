# frozen_string_literal: true

module RequestLogger
  extend ActiveSupport::Concern

  REQUEST_LOG_IGNORED_ORIGINS   = %w[https://app.keygen.sh https://dist.keygen.sh].freeze
  REQUEST_LOG_IGNORED_HOSTS     = %w[get.keygen.sh bin.keygen.sh].freeze
  REQUEST_LOG_IGNORED_RESOURCES = %w[
    webhook_endpoints
    webhook_events
    request_logs
    event_logs
    accounts
    public_keys
    sessions
    searches
    analytics
    health
    stripe
    plans
  ].freeze

  REQUEST_LOG_REQUEST_HEADERS = %w[
    Accept
    Content-Length
    Content-Type
    Origin
    Host
  ]

  REQUEST_LOG_RESPONSE_HEADERS = %w[
    Content-Length
    Content-Type
    Date
    Digest
    Keygen-Account
    Keygen-Bearer
    Keygen-Date
    Keygen-Digest
    Keygen-Edition
    Keygen-Environment
    Keygen-License
    Keygen-Mode
    Keygen-Signature
    Keygen-Token
    Keygen-Version
  ]

  # NOTE(ezekg) post-quantum signatures are large, e.g. ml-dsa-87 is ~6kb encoded vs
  #             88 bytes for ed25519, and we store the signature header twice. we
  #             middle-truncate all signatures since a logged signature is only
  #             for identification, not for verification.
  REQUEST_LOG_TRUNCATED_SIGNATURE_SIZE = 16 # kept at each end

  included do
    prepend_around_action :log_request!

    private

    # FIXME(ezekg) This doesn't log rate limiting and bad request errors caught
    #              by our middleware error wrapper
    #
    def log_request!
      @request_log_start_clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      @request_log_start_time  = Time.current

      yield
    ensure
      @request_log_end_clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      queue_request_log_worker
    end

    def log_request?
      return false if
        REQUEST_LOG_IGNORED_ORIGINS.include?(request.headers['Origin'])

      return false if
        REQUEST_LOG_IGNORED_HOSTS.include?(request.host)

      controller = request.path_parameters[:controller]
      return false if
        REQUEST_LOG_IGNORED_RESOURCES.any? { controller&.include?(it) }

      Current.account.present?
    end

    def queue_request_log_worker
      return unless
        Keygen.ee? && Keygen.ee { it.entitled?(:request_logs) }

      return unless
        log_request?

      RequestLogWorker.perform_async(
        'id' => Current.request_id,
        'account_id' => Current.account.id,
        'environment_id' => Current.environment&.id,
        'requestor_type' => Current.bearer&.class&.name,
        'requestor_id' => Current.bearer&.id,
        'resource_type' => Current.resource&.class&.name,
        'resource_id' => Current.resource&.id,
        'created_date' => request_log_request_time.to_date.iso8601,
        'created_at' => request_log_request_time.iso8601(6),
        'user_agent' => request_log_user_agent,
        'ip' => request_log_ip,
        'method' => request_log_method,
        'url' => request_log_url,
        'request_headers' => request_log_request_headers,
        'request_body' => request_log_request_body,
        'response_signature' => request_log_signature,
        'response_headers' => request_log_response_headers,
        'response_body' => request_log_response_body,
        'status' => request_log_status,
        'queue_time' => request_log_request_queue_time,
        'run_time' => request_log_request_run_time,
        'ttl' => Current.account.request_log_retention_duration&.to_i,
      )
    rescue => e
      Keygen.logger.exception(e)
    end

    def request_log_request_queue_time = @request_log_start_time.to_f - request_log_request_time.to_f
    def request_log_request_run_time   = (@request_log_end_clock - @request_log_start_clock) * 1_000
    def request_log_request_time
      value = request.env['HTTP_X_REQUEST_START'] || request.env['HTTP_X_QUEUE_START'] # use these when available
      return @request_log_start_time if
        value.nil?

      # remove non-numerics
      value = value.to_s.gsub(/[^0-9]/, '')

      # convert to milliseconds compatible with Time.at()
      ms = "#{value[0, 10]}.#{value[10, 6]}".to_f

      t = Time.at(ms)
      return @request_log_start_time if
        t > @request_log_start_time # sanity check

      t
    rescue => e
      Keygen.logger.exception(e)

      @request_log_start_time # just in case
    end

    def request_log_user_agent
      if request.user_agent.present? && request.user_agent.valid_encoding?
        request.user_agent.encode('ascii', invalid: :replace, undef: :replace)
      else
        nil
      end
    end

    def request_log_ip
      request.remote_ip
    end

    def request_log_method
      request.method
    end

    def request_log_url
      if response.response_code < 500
        request.filtered_path || request.original_fullpath
      else
        request.original_fullpath
      end
    end

    def request_log_request_headers
      headers = REQUEST_LOG_REQUEST_HEADERS.reduce({}) do |hash, header|
        value = request.headers[header]

        hash.merge(header => value)
      end

      headers.compact
    end

    def request_log_request_body
      params = request.request_parameters.slice(:meta, :data)
      return nil unless
        params.present?

      filterer = HashFilter.new(FILTER_KEYS, values: FILTER_VALUES)
      filtered = filterer.filter(params)

      filtered.deep_transform_keys { it.to_s.camelize(:lower) }
              .to_json
    rescue => e
      Keygen.logger.exception(e)
    end

    def request_log_response_headers
      headers = REQUEST_LOG_RESPONSE_HEADERS.reduce({}) do |hash, header|
        value = case header
                when 'Keygen-Signature'
                  request_log_signature
                else
                  response.headers[header]
                end

        hash.merge(header => value)
      end

      headers.compact
    end

    def request_log_response_body
      body = response.body
      return unless
        body.present?

      mime_type, * = Mime::Type.parse(response.content_type.to_s)
      filtered     = case mime_type
                     in symbol: :jsonapi | :json
                       filterer = HashFilter.new(FILTER_KEYS, values: FILTER_VALUES)
                       params   = JSON.parse(body)

                       filterer.filter(params).to_json
                     in symbol: :text | :html
                       body
                     in symbol: :binary
                       nil # we don't ever want to store binary
                     else
                       nil
                     end

      filtered
    rescue => e
      Keygen.logger.exception(e)
    end

    def request_log_status
      response.response_code
    end

    def request_log_signature
      header = response.headers['Keygen-Signature']
      return header unless
        header.is_a?(String)

      # only the signature param is truncated so that the keyid, algorithm, and headers params are kept
      header.gsub(/(?<=signature=")[^"]+(?=")/) do |sig|
        next sig if
          sig.size <= REQUEST_LOG_TRUNCATED_SIGNATURE_SIZE * 2 # nothing to truncate

        "#{sig.first(REQUEST_LOG_TRUNCATED_SIGNATURE_SIZE)}...#{sig.last(REQUEST_LOG_TRUNCATED_SIGNATURE_SIZE)}"
      end
    end
  end
end
