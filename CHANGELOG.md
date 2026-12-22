# Changelog

## 2.16.1 — 2026-12-22

### Added

- A benchmark you can run from this repository: `bundle exec ruby benchmarks/evaluation.rb`. It times in-process flag evaluation on five flags, from a plain boolean to one gated on prerequisites, and prints the median and p99 for each. Results are at https://featureflip.io/docs/sdks/benchmarks/. The gem itself has no functional changes.

### Changed

- The README's Puma example now uses `before_worker_boot`, the hook name on Puma 7, and restarts the client only when one exists.

## 2.16.0 — 2026-11-18

### Added

- Rails integration. In a Rails app the gem now loads a railtie that starts the client when the app boots. Set options on `config.featureflip` (any `Featureflip::Config` option, with the SDK key from `sdk_key`, `FEATUREFLIP_SDK_KEY` or `credentials.featureflip.sdk_key`) and read the client from `Rails.application.config.featureflip_client`. With no key it logs a warning and starts nothing. The client is closed when the process exits. Rails is not a dependency of the gem, and apps without Rails load nothing extra.

### Fixed

- A forked worker (Puma `preload_app!`, Unicorn, Passenger) no longer re-sends the analytics events the parent had queued before the fork. The worker inherited a copy of the parent's event queue and sent it when it called `restart` or when its client was closed at exit, so every pre-fork event reached the server once per worker plus once from the parent. A worker now drops that inherited copy and sends only the events it records itself; the parent still sends its own. (#5778)

## 2.15.0 — 2026-11-16

### Security

- The SDK key is now redacted from every log line the SDK emits, including error messages from the HTTP stack, and from the message of the `InitializationError` raised when the first fetch fails. Your own logger is wrapped, not modified. (#5167)

### Changed

- A client now works from a copy of the `Config` made when it is created, so changing a `Config` after `Client.get` no longer affects the running client.

## 2.14.0 — 2026-11-07

### Added

- Opt-in snapshot store: with `snapshot_store` set, the SDK saves the flag configuration as it receives it, and a later start that can't reach the Evaluation API loads the saved copy instead of serving defaults. A built-in `FileSnapshotStore` writes it to a local file, and you can implement the store interface to share one snapshot through something like Redis. A snapshot older than `max_snapshot_age_seconds` (24 hours by default) is ignored. `client.startup_info` reports whether the client started from the live API, a snapshot, or neither. Off unless you set it. (#4652)

### Security

- The shared core no longer writes the full SDK key to the log at INFO when it shuts down. Versions 2.0.0 through 2.13.1 logged `Featureflip: core shut down for SDK key <key>` on every shutdown. If your application logs at INFO, treat SDK keys that appear in those logs as exposed and rotate them. (#5152)

## 2.13.1 — 2026-10-30

### Fixed

- A rollout whose Bucket by value is an `Array` or `Hash` (empty or not) can't be bucketed, so the rule is skipped like one with no value. It used to hash `value.to_s`, which put the context in a different bucket than the evaluation engine and the other SDKs. (#4572)
- `user_id` is now the canonical user-identifier spelling, with `userId` accepted as an alias. A targeting condition on `user_id` or `userId` resolves the same identity for either spelling (`user_id` first, then `userId`), where a condition on `user_id` used to miss a context that only set `userId`. A context that sets both spellings now buckets on `user_id`, and a rollout with no Bucket by defaults to `user_id`. (#4518)

## 2.13.0 — 2026-10-26

### Added

- The `Evaluation` analytics event now carries the evaluation `reason` (`rule-match`, `fallthrough`, `flag-disabled`, `prerequisite-failed`, `error` or `flag-not-found`) and, on a rule match, the matched `ruleId`, and now also `prerequisiteKey` when a prerequisite failed. Absent fields are omitted. The public API is unchanged. (#4268)
- A read whose evaluation raises now records an `Evaluation` event with reason `error`, as the other server SDKs do. It previously recorded none. (#4268)

### Fixed

- A `BigDecimal` rollout bucket value of 1e21 or more now converts to a Float, like a non-integral one, instead of expanding to its full integer digits. A huge exponent such as `BigDecimal("1E+999999999")` no longer builds a billion-digit string on every evaluation. A context bucketed on an integral `BigDecimal` at or above 1e21 may get a different variant. (#4246)

## 2.12.0 — 2026-10-22

### Changed

- A percentage rollout that can't bucket the context (no `user_id`, or no value for its bucket-by attribute) now skips the rule and evaluation continues with the next rule or the fallthrough. Previously the SDK served the rollout's first variation, which is the variation being rolled out. A warning is logged once per flag and rule. (#4236)
- Decimal numbers used as a rollout bucket value now hash in one canonical spelling shared with the Evaluation API (for example `1.0` hashes as `1`), so the same context gets the same variant in every SDK. Integer values are unchanged. A context whose user id is a non-integer number may get a different variant. A `BigDecimal` with no fractional part hashes as its exact integer digits; any other `BigDecimal` is converted to a float first. (#4236)
- Malformed variation references now evaluate to reason `Error` the way the Evaluation API does. A rule or fallthrough that serves a key the flag doesn't define (the detail already reported `Error` and the default) no longer reports the rule id, and a served empty-string key with no empty-string variation is now an `Error` too. A flag whose prerequisite serves an undefined variation, or whose own off variation is undefined, now reports `Error` (still serving its off variation) instead of `PrerequisiteFailed` or `FlagDisabled`. (#4236)

## 2.11.0 — 2026-10-20

### Added

- `wrapper_name:` and `wrapper_version:` on `Featureflip::Config`, for libraries that wrap this SDK, such as the OpenFeature provider. The wrapper's token follows the SDK's in the User-Agent on the flag fetch, event post and SSE stream, e.g. `featureflip-ruby/<version> my-wrapper/1.0.0`, so usage through the wrapper can be counted. A name that is not a valid HTTP product token is ignored with a logged warning rather than failing construction, and the wrapper does not trigger the "different config" warning. (#4154)

## 2.10.0 — 2026-10-09

### Added

- `Client#on_update` (and `Featureflip.on_update`) subscribes to flag-configuration changes. The listener receives the keys whose configuration changed, batched into one call per update: flags added, removed or modified, plus flags that reference an edited segment and flags depending on a changed flag through a prerequisite, whose evaluated value moves even though their own configuration did not. The initial load does not fire, and neither does an identical poll or a redelivered SSE event, so the hook reports changes rather than traffic. A raising listener is logged and isolated. The call returns an unsubscribe callable, and closing a handle drops every subscription that handle made without touching other handles on the same SDK key. This brings Ruby to parity with the Python, Java, Go and JavaScript SDKs. (#3643)

## 2.9.0 — 2026-09-18

### Fixed

- The polling fallback no longer ends the SSE stream. After `max_stream_retries` (5) consecutive failures — about 31 seconds of unreachability, so an edge incident, a bad deploy or a network partition — the streaming thread called `on_give_up` and exited, and the core cleared its handler, so nothing could ever restart streaming: the process lost real-time updates until it was restarted (or `Featureflip.restart` was called by hand for fork-safety) and polled `/v1/sdk/flags` every 30 seconds indefinitely. Flag changes, kill switches included, then arrived up to a poll interval late. Polling is now additive — it covers the outage while the stream keeps retrying underneath at the capped, jittered backoff, and the next delivered frame retires the poller. The poller is retired from the frame-delivery path rather than when the stream next drops, because a healthy stream blocks in its read loop for its whole lifetime and a poller left running beside it reverts SSE deltas with its own whole-store replaces. (#3071)

## 2.8.0 — 2026-09-01

### Fixed

- A condition operator is now recognised however it is spelled: `NotEquals`, `notequals`, `NOTEQUALS` and `not_equals` all resolve to the same operator. This SDK previously matched the canonical PascalCase label exactly and treated every other spelling as unrecognised — and an unrecognised operator fails closed (#2262), so a mis-spelled operator matched nobody rather than erroring. The go and php SDKs each applied a *different* rule: go folded case but kept underscores, so it resolved `notequals` and rejected `not_equals`, while php inserted underscores ahead of PascalCase runs and did exactly the reverse. Each accepted a form the other refused, so one saved rule could serve different variations to two users purely by which SDK their service ran. All four now normalise by removing underscores and folding case — the one rule that is a superset of all four previous ones, so no SDK gets stricter and no configuration that evaluated before stops doing so. (#2374)

- The operator is resolved **once** per condition and every subsequent lookup keys off that value, not just the dispatch arm. The operator name also selects the case-sensitivity set and the numeric-coercion set, so normalising at the dispatch alone would have made a mis-cased `MatchesRegex` match case-insensitively where its canonical spelling does not, and dropped a mis-cased `NotEquals` onto the string path, comparing `"1"` against `"1.0"` lexically. (#2374)

- The fail-closed guarantee is unchanged and re-asserted: this resolves *spellings*, it does not invent operators. A name that is not an operator is still unrecognised and still matches nothing before `negate` can invert it. (#2262)

## 2.7.0 — 2026-08-26

### Changed

- A `Before`/`After` date operand that matches the ISO grammar but names no real calendar day now matches nothing, where it previously **rolled over into the following month**. `2024-02-30` resolved to 2024-03-01, `2023-02-29` (2023 is not a leap year) to 2023-03-01 and `2024-04-31` to 2024-05-01 — so a rule evaluated against a date its author never wrote. The evaluation engine and the C#, Go, Python and Java SDKs have always rejected these, so this converges the SDKs rather than making this one an outlier; until now a single saved rule could serve different variations to two users purely by which SDK their service ran. Follows #2480, which pinned the date *grammar* — an unreal day is **inside** that grammar, because a character class cannot express "is a real day", so the grammar guard was silent on it. (#2491)

- The leap-year rule is applied in full, including the century exception: `1900-02-29` and `2100-02-29` match nothing (divisible by 100 but not 400), while `2000-02-29` and `2024-02-29` continue to match. The check runs on the operand's **written** date, before any offset is applied, so `2024-02-30T00:00:00+05:00` is rejected even though it would resolve to 2024-02-29T19:00Z — a date that does exist. (#2491)

**If you have a targeting rule using one of these operands**, rewrite it as the date you meant. The Management API has rejected an unreal day on write since #2480 (`PortableDateOperand` round-trips every grammar-matched operand through the engine's parser), so a rule saved from that release onward cannot carry one — only rules saved earlier are affected.

### Fixed

- An explicit `client.flush` no longer opens a second drain loop while one is already running. The in-flight latch added for #2456 guarded only the batch-size trigger, so the periodic flush, an explicit `client.flush` and a size-triggered flush could enter the loop together — two request streams against an endpoint the backoff gate exists to protect, and worse, a success in one cleared the gate a failure in the other had just armed, re-opening the one-request-per-evaluation behaviour outright. A caller arriving while a drain is running now waits for it and returns, matching the js and node SDKs. Shutdown still bypasses coalescing, because it is the last drain there will ever be. (#2477)

- A `Before`/`After` date operand that resolves outside the representable date range now matches nothing, where it previously resolved to a real instant. The evaluation engine parses with `DateTimeOffset.TryParse`, so its accepted range is 0001-01-01T00:00:00Z to 9999-12-31T23:59:59.999Z and it matches nothing outside that; this SDK resolved past **both** ends, so a single saved rule served different variations to two users purely by which SDK their service ran. (#2500)

- The two reachable shapes are a **year-zero** operand and an operand carried out of range **by its offset**. `0000-01-01` is inside the ISO grammar and is a real proleptic date (`0000-02-29` exists — year 0 is divisible by 400), so neither #2480's grammar guard nor #2491's calendar-day check excluded it. Separately, `[0-9]{4}` constrains only the **written** year while a timezone offset moves the resolved instant, so `0001-01-01T00:00:00+05:00` fell below the floor and `9999-12-31T23:59:59-05:00` rose above the ceiling from years the grammar allows. The check therefore runs on the **resolved** instant — deliberately unlike #2491's, which runs on the written date. (#2500)

- The exact boundaries remain accepted: `0001-01-01`, `0001-01-01T05:00:00+05:00`, `9999-12-31T23:59:59Z` and `9999-12-31T18:59:59-05:00` all still resolve. (#2500)

**If you have a targeting rule using one of these operands**, rewrite it as the date you meant. The Management API has rejected them on write since #2480 (`PortableDateOperand` round-trips every grammar-matched operand through the engine's own parser, so it inherits the range bound), meaning only rules saved before that release can carry one.

- The first SSE reconnect after a healthy stream drops is now jittered to `[d/2, d]`, like every other backoff level. The drops this absorbs are fleet-wide — a single edge event severs every stream at once — so every client re-entered the backoff together and waited an identical delay, republishing the drop's own synchronisation as a reconnect spike one backoff later. Measured in production: a drop spread across 2.5–3.0 ms produced a reconnect spread of 26–46 ms. The delay never exceeds the previous one and stays strictly positive, so a stream that fails immediately still cannot busy-loop. (#2508)

## 2.6.1 — 2026-08-24

### Fixed

- A date operand is now trimmed of exactly the whitespace the evaluation engine trims (tab, newline, vertical tab, form feed, carriage return and space), and is rejected outright if it still carries a NUL, another control character, or a non-ASCII whitespace character. Each SDK had been relying on its own language's `trim`, and no two of those cover the same set, so the same operand could match on one SDK and match nothing on another. (#2468)
- A date operand written with a space separator (`2024-01-01 00:00:00`), without seconds (`2024-01-01T00:00`), or with a basic offset (`+0500`) now parses. `Time.iso8601` rejects all three, so they were matching nothing here while the engine accepted them. (#2468)
- An ISO-8601 operand naming hour 24 (`2024-01-01T24:00:00`) matches nothing, rather than rolling over to the next day. (#2468)

## 2.6.0 — 2026-08-24

### Fixed

- Analytics events survive a failed send instead of being discarded. The queue was drained before the POST and the batch dropped on any failure, so every rejection cost that batch permanently — and the production edge answers this endpoint with a 503 at a low but constant rate, so the loss was steady rather than exceptional. A batch that fails for a reason a later attempt could get past — any 5xx, a 429, or a transport error or timeout — now goes back to the front of the queue and the next flush re-sends it. One the server will reject identically forever — 401/403 for a rejected SDK key, 400 for a malformed body — is still dropped, but now says so. Every failure is logged either way, so this does not hide the rejections it recovers from. (#2456)

### Added

- The event queue is bounded, at 10,000 events by default. Past the bound the oldest events are shed and the number dropped is logged, so an endpoint that stays down cannot grow the buffer without limit. (#2456)

### Changed

- `flush` sends at most `flush_batch_size` events per request instead of posting the whole queue in one. That only mattered once failed batches started being kept: a sustained outage can leave the queue sitting at its 10,000-event bound, and a body that large risks an outright rejection — which, being non-retryable, would have dropped the entire backlog through the very path meant to preserve it. A batch the server rejects permanently is dropped and the drain moves on to the events behind it, so one bad batch cannot block the backlog. (#2456)

- A re-queued batch no longer makes every subsequent tracked event trigger its own send. Keeping a failed batch leaves the queue at or above `flush_batch_size`, which would otherwise turn a failing endpoint into one request per evaluation. The batch-size trigger now stands down for one `flush_interval` after a retryable failure, and only one size-triggered flush runs at a time; the background flush thread remains the retry vehicle. (#2456)

## 2.5.2 — 2026-08-23

### Fixed

- A failed flag fetch no longer costs two requests. `get_flags` retried once on a 5xx before raising, which doubled request volume against a backend that was already failing and blocked for a second inside the `init_timeout` budget on cold start. The poller re-fetches every `poll_interval` and the streaming source reconnects with backoff, so the inner retry added nothing. Event delivery keeps its retry — `EventProcessor#flush` clears the queue before sending, so a dropped batch is unrecoverable. (#2454)

## 2.5.1 — 2026-08-23

### Fixed

- An unrecognised condition operator now fails closed instead of matching every user. The default arm returned `false`, which a negated condition then inverted to `true` — so a config naming an operator the SDK did not know could silently target everyone. (#2262)
- `identify()` and `track()` put the same payload on the wire as every other server SDK. The field set and shapes had drifted per language, so the same call produced different events depending on which SDK sent it. (#2359)

## 2.5.0 — 2026-08-20

### Fixed

- `initialized?` returns `false` after `close`. Every variation accessor was already guarded, so a closed client correctly served defaults while still claiming to be initialized. (#2287)

- Config payloads that violate the wire contract are rejected instead of being stored as-is and silently mis-evaluated. Values are compared against string literals, so a non-conforming payload was accepted without error and then targeted incorrectly forever. (#2285)
### Changed

- A type-mismatched read returns the caller's default and reports `'Error'`, instead of doing no type checking at all and handing back the served value. Reading a String flag through a number accessor, say, is now detectable rather than silent. Matching reads and the generic/JSON accessors are unchanged. (#2286)

## 2.4.2 — 2026-08-05

### Fixed

- `LICENSE` is now the verbatim Apache-2.0 text. Three phrases in the operative sections had been reworded and the appendix dropped, which left automated license scanners unable to identify it. The license itself is unchanged; the file now says what it always claimed to.

## 2.4.1 — 2026-07-30

### Fixed

- **A same-version flag delta is no longer discarded.** `FlagStore#upsert` rejected any incoming flag whose version was not strictly greater than the stored one. Because the wire version is second-granular, two edits to one flag inside the same wall-clock second carry an identical version, so the second edit's configuration was dropped — and with streaming enabled there is no polling snapshot to correct it, leaving evaluations on the pre-edit configuration until an SSE `sync` or reconnect. Only strictly older configurations are now treated as stale (#2101).

## 2.4.0 — 2026-07-29

### Added

- **`onEvaluation` inspector callback.** `inspectors` config option registering in-process observers fired on every evaluation (#1914).

### Fixed

- A served variation key the flag does not define now reports reason `Error` with the caller's default, instead of a misleading success reason (#1989).
- An explicit `"flags": null` in a response payload no longer hangs initialization (#1934).

## 2.3.0 — 2026-07-13

### Fixed

- Outage-recovery hardening: infinite SSE read timeout and `sync` applied as a full store replace (#1869, #1896).
- SSE streaming hardening: chunk buffering, a liveness watchdog, and clean-EOF backoff (#1891, #1892, #1893).

## 2.2.0 — 2026-06-19

### Added

- **Semantic-version condition operators** (`SemverEquals`, `SemverGreaterThan`, `SemverGreaterThanOrEqual`, `SemverLessThan`, `SemverLessThanOrEqual`) for local rule evaluation, comparing per semver precedence rather than as decimals (#1434).

### Fixed

- `logger` is declared as a runtime dependency — without it the suite fails on Ruby 3.5+/4.0, where it is no longer a default gem (#1474).
- Relational operators match against **any** supplied condition value (#1443).
- `MatchesRegex` is case-sensitive, matching the engine. Invalid patterns fail safe to no-match, and a per-`Regexp` `timeout: 0.1` bounds catastrophic backtracking (#1453, #1460).
- `Before`/`After` date operators aligned with the engine (#1455).
- Type-aware numeric coercion for `Equals`/`In` (#1458).
- Keyless rollouts serve the control variation deterministically (#1457).
- Segment-keyed rules with no segment source fail closed. Ruby needed an explicit non-empty check, since `""` is truthy (#1459).
- Environment-level percentage rollouts with no variations no longer raise (#1469).

## 2.1.0 — 2026-05-27

### Added

- **Prerequisite flag evaluation.** Flags can declare prerequisites that must serve a specific variation for the flag to evaluate normally. When a prerequisite is not satisfied, the flag serves its off-variation with reason `PrerequisiteFailed` and a `prerequisite_key` field on `EvaluationDetail`.
- Recursive prerequisite resolution with per-call memoization and a depth cap (`MAX_PREREQUISITE_DEPTH = 10`).
- `Evaluator#evaluate_with_shared_memo` for batch evaluations to share prerequisite results.

## 2.0.0

### Breaking Changes

- **`Client.new` is no longer public.** Use `Client.get(sdk_key)` or `Client.get(sdk_key, config: config)` instead.
- The SDK now enforces singleton-by-construction: same SDK key returns handles sharing one set of connections and background threads.

### Added

- `Client.get(sdk_key, config:)` — factory method that returns a handle backed by a refcounted shared core.
- Multiple handles for the same SDK key share resources. Closing the last handle cleans up.
- `Featureflip.configure` continues to work unchanged.

## 1.0.1

- Initial public release.
