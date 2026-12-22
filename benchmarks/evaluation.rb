# frozen_string_literal: true

# In-process flag-evaluation microbenchmark (not part of the rspec suite or CI).
#
# Measures Featureflip::Evaluation::Evaluator#evaluate only: one flag against one
# context. No network, no store lookup, no event queue. Scenarios are the
# engine-generated `bench-*` flagVectors in spec/golden/vectors.json.
#
# Run from packages/ruby-sdk:
#   bundle exec ruby benchmarks/evaluation.rb
# Env: FEATUREFLIP_BENCH_WARMUP (default 100000), FEATUREFLIP_BENCH_ITERATIONS (default 200000).
# Prints one compact JSON line per scenario on stdout; diagnostics go to stderr.

require "json"
require_relative "../lib/featureflip"

FIXTURE = File.expand_path("../spec/golden/vectors.json", __dir__)

def build_condition(d)
  Featureflip::Models::Condition.new(
    attribute: d["attribute"], operator: d["operator"], values: d["values"], negate: d["negate"] || false
  )
end

def build_condition_group(d)
  Featureflip::Models::ConditionGroup.new(
    operator: d["operator"] || "And", conditions: (d["conditions"] || []).map { |c| build_condition(c) }
  )
end

def build_serve(d)
  return nil if d.nil?

  variations = d["variations"]&.map { |v| Featureflip::Models::WeightedVariation.new(key: v["key"], weight: v["weight"]) }
  Featureflip::Models::ServeConfig.new(
    type: d["type"], variation: d["variation"], bucket_by: d["bucketBy"], salt: d["salt"], variations: variations
  )
end

def build_rule(d)
  Featureflip::Models::TargetingRule.new(
    id: d["id"], priority: d["priority"],
    condition_groups: (d["conditionGroups"] || []).map { |g| build_condition_group(g) },
    serve: build_serve(d["serve"]), segment_key: d["segmentKey"]
  )
end

def build_flag(d)
  Featureflip::Models::FlagConfiguration.new(
    key: d["key"], version: d["version"], type: d["type"], enabled: d["enabled"],
    variations: (d["variations"] || []).map { |v| Featureflip::Models::Variation.new(key: v["key"], value: v["value"]) },
    rules: (d["rules"] || []).map { |r| build_rule(r) },
    fallthrough: build_serve(d["fallthrough"]),
    off_variation: d["offVariation"],
    prerequisites: (d["prerequisites"] || []).map do |p|
      Featureflip::Models::Prerequisite.new(
        prerequisite_flag_key: p["prerequisiteFlagKey"], expected_variation_key: p["expectedVariationKey"]
      )
    end
  )
end

def build_segment(d)
  Featureflip::Models::Segment.new(
    key: d["key"], version: d["version"],
    conditions: (d["conditions"] || []).map { |c| build_condition(c) },
    condition_logic: d["conditionLogic"] || "And"
  )
end

def percentile(sorted, pct)
  sorted[(pct * sorted.length).ceil - 1]
end

warmup = Integer(ENV.fetch("FEATUREFLIP_BENCH_WARMUP", "100000"))
iterations = Integer(ENV.fetch("FEATUREFLIP_BENCH_ITERATIONS", "200000"))
yjit = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?
runtime = "#{RUBY_DESCRIPTION.split(" (").first}#{yjit ? " (+YJIT)" : " (YJIT off)"}"

vectors = JSON.parse(File.read(FIXTURE))["flagVectors"].select { |v| v["id"].start_with?("bench-") }
if vectors.length != 5
  warn "expected 5 bench- vectors, found #{vectors.length}"
  exit 1
end

evaluator = Featureflip::Evaluation::Evaluator.new
sink = nil

vectors.each do |v|
  all_flags = v["flags"].to_h { |f| [f["key"], build_flag(f)] }
  segments = (v["segments"] || []).to_h { |s| [s["key"], build_segment(s)] }
  flag = all_flags[v["flagKey"]]
  ctx = if v.key?("wireContext")
    v["wireContext"].dup
  else
    c = { "userId" => v.dig("context", "userId") }
    (v.dig("context", "attributes") || {}).each { |k, val| c[k] = val }
    c
  end
  get_segment = ->(k) { segments[k] }

  result = evaluator.evaluate(flag, ctx, get_segment: get_segment, all_flags: all_flags)
  exp = v["expected"]
  got_rule = result.rule_id
  ok = result.variation_key == exp["variation"] && result.reason == exp["reason"]["kind"] &&
    (!exp["reason"].key?("ruleId") || got_rule == exp["reason"]["ruleId"])
  unless ok
    warn "correctness mismatch for #{v["id"]}: got #{result.variation_key}/#{result.reason}/#{got_rule.inspect}, " \
         "expected #{exp.inspect}"
    exit 1
  end

  warmup.times { sink = evaluator.evaluate(flag, ctx, get_segment: get_segment, all_flags: all_flags) }

  durations = Array.new(iterations)
  iterations.times do |i|
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
    sink = evaluator.evaluate(flag, ctx, get_segment: get_segment, all_flags: all_flags)
    durations[i] = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - t0
  end

  durations.sort!
  puts JSON.generate(
    "featureflipBench" => 1, "sdk" => "ruby", "scenario" => v["id"], "warmup" => warmup,
    "iterations" => iterations, "p50Ns" => percentile(durations, 0.50), "p99Ns" => percentile(durations, 0.99),
    "meanNs" => (durations.sum / iterations.to_f).round, "runtime" => runtime
  )
end

warn "sink: #{sink.class}"
