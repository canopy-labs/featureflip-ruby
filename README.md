# Featureflip Ruby SDK

Ruby SDK for [Featureflip](https://featureflip.io) - evaluate feature flags locally with near-zero latency.

## Installation

Add to your Gemfile:

```ruby
gem "featureflip"
```

Or install directly:

```bash
gem install featureflip
```

## Quick Start

```ruby
require "featureflip"

# Initialize the client (blocks until flags are loaded)
client = Featureflip::Client.get("your-sdk-key")

# Evaluate a feature flag
enabled = client.bool_variation("my-feature", { "user_id" => "user-123" }, false)

if enabled
  puts "Feature is enabled!"
else
  puts "Feature is disabled"
end

# Clean shutdown
client.close
```

## Configuration

```ruby
config = Featureflip::Config.new(
  base_url: "https://eval.featureflip.io",  # Evaluation API URL (default)
  streaming: true,                            # Use SSE for real-time updates (default)
  poll_interval: 30,                          # Polling interval in seconds
  send_events: true,                          # Enable analytics event tracking (default)
  flush_interval: 30,                         # Event flush interval in seconds
  flush_batch_size: 100,                      # Events per batch
  init_timeout: 10,                           # Max seconds to wait for initialization
  connect_timeout: 5,                         # HTTP connection timeout in seconds
  read_timeout: 10,                           # HTTP read timeout in seconds
  max_stream_retries: 5,                      # SSE retries before falling back to polling
)

client = Featureflip::Client.get("your-sdk-key", config: config)
```

The SDK key can also be set via the `FEATUREFLIP_SDK_KEY` environment variable.

To let a process that starts while the Evaluation API is unreachable serve its last known flags, pass `snapshot_store: Featureflip::FileSnapshotStore.new("/path/to/snapshot.json")` (and optionally `max_snapshot_age_seconds:`, default 86400). It is off unless you set it. See the [Ruby SDK docs](https://featureflip.io/docs/sdks/ruby/#starting-during-an-outage).

## Singleton Convenience API

For applications that use a single client instance:

```ruby
Featureflip.configure do |c|
  c.sdk_key = "your-sdk-key"
  c.base_url = "https://eval.featureflip.io"
  c.streaming = true
end

enabled = Featureflip.bool_variation("my-feature", { "user_id" => "123" }, false)

# On shutdown
Featureflip.close
```

## Lifetime

`Client.get` returns handles backed by a shared core keyed by SDK key. Multiple calls with the same key share one set of connections and background threads:

```ruby
client1 = Featureflip::Client.get("sdk-key")
client2 = Featureflip::Client.get("sdk-key")
# client1 and client2 share the same underlying resources

client1.close  # Resources still alive — client2 holds a reference
client2.close  # Now resources are cleaned up
```

This makes the SDK safe to use in dependency injection containers regardless of lifetime registration (singleton, scoped, or transient).

## Evaluation

Context can use string or symbol keys:

```ruby
context = { user_id: "123", email: "user@example.com" }
# or
context = { "user_id" => "123", "email" => "user@example.com" }

# Boolean flag
enabled = client.bool_variation("feature-key", context, false)

# String flag
tier = client.string_variation("pricing-tier", context, "free")

# Number flag
limit = client.number_variation("rate-limit", context, 100)

# JSON flag
config = client.json_variation("ui-config", context, { "theme" => "light" })
```

### Detailed Evaluation

```ruby
detail = client.variation_detail("feature-key", { user_id: "123" }, false)

detail.value          # The evaluated value
detail.reason         # "RuleMatch", "Fallthrough", "FlagDisabled", "FlagNotFound"
detail.rule_id        # Rule ID if reason is "RuleMatch"
detail.variation_key  # Key of the matched variation
```

### Reacting to flag changes

```ruby
unsubscribe = client.on_update do |changed_keys|
  Rails.logger.info("flags changed: #{changed_keys.join(', ')}")
end

unsubscribe.call # stop listening
```

The block runs on the SDK's streaming or polling thread, so keep it short. Hand
real work to a queue. The initial flag load does not fire; only later changes
do. Closing the client drops its subscriptions.

## Event Tracking

```ruby
# Track custom events
client.track("checkout-completed", { user_id: "123" }, { total: 99.99 })

# Record an identify event for analytics (does not affect flag evaluation)
client.identify({ user_id: "123", email: "user@example.com", plan: "pro" })

# Force flush pending events
client.flush
```

Featureflip counts each event name, per environment. The metadata you pass is transmitted with the event but is not stored, and event counts are not surfaced in the app or API.

## Testing

Use the test client for deterministic unit tests with no network calls:

```ruby
client = Featureflip::Client.for_testing(
  "my-feature" => true,
  "pricing-tier" => "pro"
)

client.bool_variation("my-feature", {}, false)      # => true
client.string_variation("pricing-tier", {}, "free")  # => "pro"
client.bool_variation("unknown", {}, false)           # => false (default)
```

## Rails Setup

In a Rails app the gem starts the client for you at boot. Configure it in `config/application.rb` or an environment file:

```ruby
config.featureflip.sdk_key = ENV["FEATUREFLIP_SDK_KEY"] # optional, see below
config.featureflip.poll_interval = 60
```

Any `Featureflip::Config` option can be set on `config.featureflip`. The key is read from `config.featureflip.sdk_key`, then the `FEATUREFLIP_SDK_KEY` environment variable, then `credentials.featureflip.sdk_key`. If none is set, a warning is logged and no client is started.

```ruby
Rails.application.config.featureflip_client.bool_variation("my-feature", { "user_id" => "123" }, false)
Featureflip.bool_variation("my-feature", { "user_id" => "123" }, false) # same client
```

The client is closed when the process exits. For Puma cluster mode, Unicorn and Passenger, respawn the background threads in each worker:

```ruby
# config/puma.rb (on Puma 6 and earlier the hook is on_worker_boot)
before_worker_boot do
  Featureflip.restart if defined?(Featureflip) && Featureflip.default_client
end
```

## Features

- **Local evaluation** - Near-zero latency after initialization
- **Real-time updates** - SSE streaming with automatic polling fallback
- **Event tracking** - Automatic batching and background flushing
- **Test support** - `for_testing` factory for deterministic unit tests
- **Thread-safe** - Mutex-protected flag store and event queue
- **Fork-safe** - `restart` method for Puma/Unicorn/Passenger worker processes
- **No HTTP gem** - Uses Ruby stdlib (`net/http`, `digest/md5`), plus the `logger` gem
- **OpenFeature** - use the [featureflip-openfeature](https://featureflip.io/docs/integrations/openfeature/#ruby) provider

## Requirements

- Ruby 3.2+

## Development

```bash
# Install dependencies
bundle install

# Run tests
bundle exec rspec

# Run specific test file
bundle exec rspec spec/featureflip/evaluation/evaluator_spec.rb
```

## License

Apache-2.0
