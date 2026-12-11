# frozen_string_literal: true

require 'json'
require 'net/http'
require 'openssl'
require 'timeout'
require 'uri'

module Betteruptime
  # Sends the heartbeat ping to Better Stack.
  #
  # The ping URL comes from the configuration (heartbeat_urls or
  # BETTERUPTIME_HEARTBEAT_URL_<NAME>). Without one, the heartbeat list is read from
  # the API once and kept for heartbeat_cache_ttl seconds, instead of on every ping.
  class Api
    # Better Stack could not be reached or answered with an error
    class Error < StandardError; end
    # There is no heartbeat with this name in Better Stack
    class UnknownHeartbeat < Error; end

    NETWORK_ERRORS = [
      SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError
    ].freeze

    @cache_lock = Mutex.new

    class << self
      # name => ping URL, read from the API and kept for heartbeat_cache_ttl seconds
      def heartbeat_urls
        @cache_lock.synchronize do
          if @heartbeat_urls.nil? || expired?
            @heartbeat_urls = fetch_heartbeat_urls
            @fetched_at = monotonic_now
          end
          @heartbeat_urls
        end
      end

      def reset_cache!
        @cache_lock.synchronize { @heartbeat_urls = nil }
      end

      # GET with timeouts. Any failure becomes Betteruptime::Api::Error.
      def request(uri, authorized: false)
        response = get(uri, authorized ? { 'Authorization' => "Bearer #{Betteruptime.configuration.api_token}" } : {})
        raise Error, "#{uri.host} answered #{response.code}" if !response.is_a?(Net::HTTPSuccess)

        response.body
      rescue *NETWORK_ERRORS => e
        raise Error, "#{uri.host}: #{e.class}: #{e.message}"
      end

      private

      def get(uri, headers)
        config = Betteruptime.configuration
        Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                            open_timeout: config.open_timeout,
                                            read_timeout: config.read_timeout) do |http|
          http.request(Net::HTTP::Get.new(uri, headers))
        end
      end

      def expired?
        monotonic_now - @fetched_at > Betteruptime.configuration.heartbeat_cache_ttl
      end

      def monotonic_now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # follows the API pagination, so no heartbeat is missed when there are many
      def fetch_heartbeat_urls
        urls = {}
        next_page = Betteruptime.configuration.api_url

        while next_page
          body = parse_page(URI(next_page))
          body.fetch('data', []).each do |heartbeat|
            urls[heartbeat.dig('attributes', 'name')] = heartbeat.dig('attributes', 'url')
          end
          next_page = body.dig('pagination', 'next')
        end

        urls
      end

      def parse_page(uri)
        JSON.parse(request(uri, authorized: true))
      rescue JSON::ParserError => e
        raise Error, "#{uri.host} answered invalid JSON: #{e.message}"
      end
    end

    attr_reader :name

    def initialize(name)
      @name = name.to_s
    end

    def ping_heartbeat
      self.class.request(URI(ping_url))
      true
    end

    private

    def ping_url
      Betteruptime.configuration.heartbeat_url_for(name) ||
        self.class.heartbeat_urls[name] ||
        raise(UnknownHeartbeat, "No Better Stack heartbeat named #{name}")
    end
  end
end
