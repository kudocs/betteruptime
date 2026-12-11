# frozen_string_literal: true

require 'logger'
require 'stringio'
require File.expand_path('../spec_helper', __dir__)
require File.expand_path('../../lib/betteruptime', __dir__)

RSpec.describe Betteruptime::GenericJob do
  let(:api) { instance_double(Betteruptime::Api, ping_heartbeat: true) }
  let(:log) { StringIO.new }

  before do
    allow(Betteruptime::Api).to receive(:new).and_return(api)
    Betteruptime.configuration.clear!
    Betteruptime.configuration.logger = Logger.new(log)
    Betteruptime.configure do |config|
      config.add_job :test_job, -> { 'executed' }
      config.add_job :failing_job, -> { raise 'Queue too large' }
    end
  end

  it 'looks up the job by name and calls its block' do
    job = Betteruptime.configuration.jobs.find { |j| j.name.to_s == 'test_job' }
    expect(job.block).to receive(:call).and_call_original

    described_class.new.perform('test_job')
  end

  it 'pings the heartbeat after the check passes' do
    expect(api).to receive(:ping_heartbeat)

    described_class.new.perform('test_job')
  end

  it 'does not ping and logs the reason when the check fails' do
    expect(api).not_to receive(:ping_heartbeat)

    described_class.new.perform('failing_job')

    expect(log.string).to include('WARN', 'failing_job check failed, heartbeat not sent: RuntimeError: Queue too large')
  end

  it 'logs an error when the ping fails' do
    allow(api).to receive(:ping_heartbeat).and_raise(Betteruptime::Api::Error, 'uptime.betterstack.com answered 503')

    expect { described_class.new.perform('test_job') }.not_to raise_error
    expect(log.string).to include('ERROR', 'test_job passed but the heartbeat ping failed: ' \
                                           'uptime.betterstack.com answered 503')
  end

  it 'raises when Better Stack has no heartbeat with this name' do
    allow(api).to receive(:ping_heartbeat)
      .and_raise(Betteruptime::Api::UnknownHeartbeat, 'No Better Stack heartbeat named test_job')

    expect { described_class.new.perform('test_job') }.to raise_error(Betteruptime::Api::UnknownHeartbeat)
  end

  it 'raises for unknown job names' do
    expect { described_class.new.perform('nonexistent') }
      .to raise_error(ArgumentError, 'Unknown betteruptime job: nonexistent')
  end
end
