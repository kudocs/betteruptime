# frozen_string_literal: true

require 'logger'

module Betteruptime
  # configuration class
  class Configuration
    DEFAULT_API_URL = 'https://uptime.betterstack.com/api/v2/heartbeats'

    attr_accessor :method, :jobs, :api_token, :api_url, :heartbeat_urls,
                  :open_timeout, :read_timeout, :heartbeat_cache_ttl
    attr_writer :logger

    def initialize
      clear!
      @api_url = DEFAULT_API_URL
      @heartbeat_urls = {}
      @open_timeout = 5
      @read_timeout = 10
      @heartbeat_cache_ttl = 3600
    end

    def add_job(name, block)
      @jobs << Job.new(name, block)
    end

    def clear!
      @jobs = []
    end

    # The ping URL of a heartbeat, set in code (heartbeat_urls) or in
    # BETTERUPTIME_HEARTBEAT_URL_<NAME>. Nil means look it up in the API by name.
    def heartbeat_url_for(name)
      heartbeat_urls[name.to_s] || heartbeat_urls[name.to_sym] ||
        ENV.fetch("BETTERUPTIME_HEARTBEAT_URL_#{name.to_s.upcase}", nil)
    end

    def logger
      @logger ||= defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger ? Rails.logger : Logger.new($stdout)
    end
  end
end
