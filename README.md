![Betteruptime](https://github.com/kudocs/coverage/blob/main/betteruptime/master/coverage/badge.svg)

# Betteruptime

A simple way to configure Better Stack (Better Uptime) heartbeats in Rails applications.

Every 5 minutes each check runs in a Sidekiq job (queue `heartbeat`). When the check passes, the
job pings the Better Stack heartbeat with the same name. When it raises, no ping is sent and
Better Stack opens an incident after the heartbeat's period + grace.

```ruby
Betteruptime.configure do |config|
  config.api_token = ENV.fetch('BETTERUPTIME_API_TOKEN', nil)

  # -- Checks --
  config.add_job :database,   -> { ActiveRecord::Base.connection.execute('select 1') }
  config.add_job :migrations, -> { ActiveRecord::Migration.check_pending! }
end
```

## Ping URLs

The ping URL of each heartbeat comes from, in this order:

1. `config.heartbeat_urls = { 'database' => 'https://uptime.betterstack.com/api/v1/heartbeat/...' }`
2. `BETTERUPTIME_HEARTBEAT_URL_<NAME>`, e.g. `BETTERUPTIME_HEARTBEAT_URL_DATABASE`
3. The Better Stack API (`api_token`), by heartbeat name. The list is read once per process and
   kept for `config.heartbeat_cache_ttl` seconds (default 3600).

## Errors

- A check that raises is logged as a warning (`[Betteruptime] <name> check failed ...`).
- A ping that fails (timeout, HTTP error) is logged as an error: Better Stack will open a false
  incident for it.
- An unknown job name or a heartbeat name that Better Stack does not have raises, so it reaches
  the error tracker.

Other options: `config.logger` (default `Rails.logger`), `config.open_timeout` (5s),
`config.read_timeout` (10s), `config.api_url`.
