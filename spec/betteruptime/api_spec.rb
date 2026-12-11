# frozen_string_literal: true

require 'socket'
require File.expand_path('../spec_helper', __dir__)
require File.expand_path('../../lib/betteruptime', __dir__)

# A tiny HTTP server on localhost: answers each path with a fixed status and body, and records requests.
class FakeBetterStack
  attr_reader :requests, :port

  def initialize(routes)
    @routes = routes
    @requests = []
    @server = TCPServer.new('127.0.0.1', 0)
    @port = @server.addr[1]
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def url(path)
    "http://127.0.0.1:#{port}#{path}"
  end

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(client)
    request_line = client.gets
    headers = {}
    while (line = client.gets) && line != "\r\n"
      key, value = line.split(': ', 2)
      headers[key.downcase] = value.strip
    end
    path = request_line.split[1]
    @requests << { path: path, authorization: headers['authorization'] }
    status, body = @routes.fetch(path, [404, ''])
    body = body.call(self) if body.respond_to?(:call)
    client.write("HTTP/1.1 #{status} X\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
  ensure
    client.close
  end
end

RSpec.describe Betteruptime::Api do
  let(:routes) { {} }
  let(:server) { FakeBetterStack.new(routes) }
  let(:config) { Betteruptime.configuration }

  def heartbeats_page(heartbeats, next_page = nil)
    JSON.generate(
      data: heartbeats.map { |name, url| { attributes: { name: name, url: url } } },
      pagination: { next: next_page }
    )
  end

  before do
    config.api_token = 'test-token'
    config.api_url = server.url('/api/v2/heartbeats')
    config.heartbeat_urls = {}
    config.heartbeat_cache_ttl = 3600
    described_class.reset_cache!
  end

  after { server.stop }

  context 'when the ping URL is configured' do
    let(:routes) { { '/ping/db' => [200, 'OK'] } }

    it 'pings it without calling the API' do
      config.heartbeat_urls = { 'database' => server.url('/ping/db') }

      expect(described_class.new(:database).ping_heartbeat).to be(true)
      expect(server.requests.map { |r| r[:path] }).to eq(['/ping/db'])
    end

    it 'reads it from BETTERUPTIME_HEARTBEAT_URL_<NAME>' do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('BETTERUPTIME_HEARTBEAT_URL_DATABASE', nil).and_return(server.url('/ping/db'))

      described_class.new('database').ping_heartbeat

      expect(server.requests.map { |r| r[:path] }).to eq(['/ping/db'])
    end
  end

  context 'when the ping URL comes from the API' do
    let(:routes) do
      {
        '/api/v2/heartbeats' => [200, lambda { |s|
          heartbeats_page({ 'database' => s.url('/ping/db') }, s.url('/api/v2/heartbeats?page=2'))
        }],
        '/api/v2/heartbeats?page=2' => [200, ->(s) { heartbeats_page({ 'redis' => s.url('/ping/redis') }) }],
        '/ping/db' => [200, 'OK'],
        '/ping/redis' => [200, 'OK']
      }
    end

    it 'sends the API token' do
      described_class.new('database').ping_heartbeat

      expect(server.requests.first[:authorization]).to eq('Bearer test-token')
    end

    it 'follows the pagination' do
      described_class.new('redis').ping_heartbeat

      expect(server.requests.last[:path]).to eq('/ping/redis')
    end

    it 'reads the heartbeat list once, not on every ping' do
      3.times { described_class.new('database').ping_heartbeat }

      expect(server.requests.count { |r| r[:path].start_with?('/api/') }).to eq(2)
      expect(server.requests.count { |r| r[:path] == '/ping/db' }).to eq(3)
    end

    it 'reads the list again when the cache expired' do
      config.heartbeat_cache_ttl = 0
      2.times { described_class.new('database').ping_heartbeat }

      expect(server.requests.count { |r| r[:path] == '/api/v2/heartbeats' }).to eq(2)
    end

    it 'raises UnknownHeartbeat when no heartbeat has the name' do
      expect { described_class.new('sidekiq').ping_heartbeat }
        .to raise_error(Betteruptime::Api::UnknownHeartbeat, 'No Better Stack heartbeat named sidekiq')
    end
  end

  context 'when Better Stack fails' do
    let(:routes) { { '/api/v2/heartbeats' => [503, 'down'], '/ping/db' => [500, 'boom'] } }

    it 'raises Api::Error when the API answers an error' do
      expect { described_class.new('database').ping_heartbeat }
        .to raise_error(Betteruptime::Api::Error, /answered 503/)
    end

    it 'raises Api::Error when the ping answers an error' do
      config.heartbeat_urls = { 'database' => server.url('/ping/db') }

      expect { described_class.new('database').ping_heartbeat }
        .to raise_error(Betteruptime::Api::Error, /answered 500/)
    end

    it 'raises Api::Error when the API answers something that is not JSON' do
      routes['/api/v2/heartbeats'] = [200, '<html>maintenance</html>']

      expect { described_class.new('database').ping_heartbeat }
        .to raise_error(Betteruptime::Api::Error, /answered invalid JSON/)
    end

    it 'raises Api::Error when the host cannot be reached' do
      config.heartbeat_urls = { 'database' => 'http://127.0.0.1:1/ping' }

      expect { described_class.new('database').ping_heartbeat }
        .to raise_error(Betteruptime::Api::Error, /ECONNREFUSED|Errno/)
    end
  end
end
