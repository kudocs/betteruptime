# frozen_string_literal: true

module Betteruptime
  # Runs one check and pings its heartbeat when the check passes.
  #
  # A failing check is expected (that is what the heartbeat watches), so it is only
  # logged. A ping that fails is logged as an error: Better Stack will report a false
  # incident. A configuration mistake (unknown job or heartbeat name) raises.
  class GenericJob < ActiveJob::Base
    def perform(name)
      job = Betteruptime.configuration.jobs.find { |j| j.name.to_s == name.to_s }
      raise ArgumentError, "Unknown betteruptime job: #{name}" if job.nil?

      return if !check_passes?(job)

      Api.new(name).ping_heartbeat
    rescue Api::UnknownHeartbeat
      raise
    rescue Api::Error => e
      heartbeat_logger.error("[Betteruptime] #{name} passed but the heartbeat ping failed: #{e.message}")
    end

    private

    def check_passes?(job)
      job.block.call
      true
    rescue StandardError => e
      heartbeat_logger.warn("[Betteruptime] #{job.name} check failed, heartbeat not sent: #{e.class}: #{e.message}")
      false
    end

    def heartbeat_logger
      Betteruptime.configuration.logger
    end
  end
end
