# Performance experiment ledger

This file records runtime and generated-lexer performance work. Each
experiment is made on its own branch from a committed baseline. A result is
kept only after focused correctness checks and a same-machine release
comparison. A winning branch is merged into `main`; this ledger records the
exact winning commit after that merge so its code can be reloaded directly.

**Completion rule:** do not start, report, or leave an experiment as active
until it has run its focused correctness gate and release benchmark, has been
explicitly accepted or rejected, its branch result is committed, and this
ledger update is committed on `main`. A winner must additionally be merged
into `main` before the next experiment starts.

## Measurement contract

Run `make benchmark-release` to export the resolved strict manifest, build
both release lexers, compare token and span streams, and check counts.
Re-run the contract before timing any change. Use the same input and round
count for both binaries, and leave other builds idle while timing.

## Current release baseline (2026-11-17)

Crystal lexer source at `8a639e05a38aa2c0a6e3e98a745da1b783796f80`
with this phase's benchmark harness, Crystal 1.22.3 and LLVM 23.1.5,
regex-automata 0.2.1 and regex-syntax 0.5.0 at `1623e24`. The Rust binary
links the vendored Logos v0.16.1 at `c7d40fa` using Rust 1.100.0
(`0ef1bc386`), the benchmark Cargo lockfile, and release LTO. Both ran
on the same Apple M4 (Mac16,12, 10 cores) under arm64 macOS 27.0.1.
Each lexer uses one worker. At 2,000 rounds each scans 44,000,000 bytes
and emits 10,000,000 tokens. The wall time includes process startup.

| Order | Generated Crystal, mean ± SD | Rust, mean ± SD | Crystal / Rust | Throughput (Crystal / Rust) |
| --- | ---: | ---: | ---: | ---: |
| Crystal first, 7 runs | 877.2 ± 100.7 ms | 80.0 ± 6.4 ms | 11.0× | 50.2 / 550.1 MB/s |
| Rust first, 7 runs | 854.7 ± 40.9 ms | 89.3 ± 5.6 ms | 9.6× | 51.5 / 492.5 MB/s |

The unwarmed trial after qualification took 739.2 ms on Crystal and 67.1 ms
on Rust. Both warm run orders remain above the 4× target. The latest
comparison uses the same checked-in input for both binaries.

```sh
make benchmark-release
export LOGOS_BENCH_ROUNDS=2000
hyperfine --shell=none --runs 1 --export-json temp/benchmark-first.json \
  temp/benchmark-crystal temp/benchmark-rust/release/logos-rust-baseline
hyperfine --shell=none --warmup 2 --runs 7 --export-json temp/benchmark-forward.json \
  temp/benchmark-crystal temp/benchmark-rust/release/logos-rust-baseline
hyperfine --shell=none --warmup 2 --runs 7 --export-json temp/benchmark-reverse.json \
  temp/benchmark-rust/release/logos-rust-baseline temp/benchmark-crystal
```

Timing used Hyperfine 2.0.0. The release guard first failed because the
Crystal executable printed a summary in place of a stream. It now checks
the exact token, error, byte span and EOF output against Rust, and verifies
5,000 tokens in a one-round run of each timed binary.

A separate exploratory run compared the public Crystal lexer with a
temporary matcher-only control. The control called the same generated
winner-table matcher on cached source bytes, advanced by the returned
match length, and counted every winner except the whitespace rule. Both
produced 5,000 tokens in one round. With the same 2,000 rounds, two warmups
and seven trials, the public lexer averaged 993.9 ± 197.3 ms and the
matcher-only control averaged 408.6 ± 37.0 ms. The gap shows room to reduce work around the generated matcher on this
input. The control bypasses the public result and error paths, so its
timing isolates the scan and minimal counting loop. Next, reproduce this
breakdown and reduce the work between a resolved match and the public
result using the release contract as the gate.

## Generated result dispatch (Phase 12)

**Kept.** The baseline is the Phase 8 release binary built at `9ac4390`.
The token enum now holds a stable registration slot. Each lex operation
reads one registration containing the generated procedure, binding and
priorities. A late registration or replacement takes effect on the next
operation, including when the caller keeps the same lexer.

The reusable matcher-only control and the public baseline both emitted
5,000 tokens per round. A diagnostic control that added the old
per-token matcher and binding lookups to the scanner loop raised the
2,000-round mean from 654 ± 155 ms to 1,087 ± 184 ms. The public baseline
in that run took 1,170 ± 229 ms. This isolated the registry lookup as a
candidate cost. The initial release A/B runs varied by order:

| 2,000 rounds, 7 runs per binary | Baseline mean ± SD | Candidate mean ± SD |
| --- | ---: | ---: |
| Baseline first | 521.0 ± 86.9 ms | 585.0 ± 133.4 ms |
| Candidate before baseline | 791.1 ± 135.1 ms | 539.6 ± 78.8 ms |

The longer confirmation used the same machine and compilers as Phase 8.
After two warmups per binary it alternated 16 adjacent pairs at 6,000
rounds, 132 MB and 30,000,000 tokens per process:

| Metric | Baseline mean ± SD | Candidate mean ± SD | Median paired reduction | Candidate wins |
| --- | ---: | ---: | ---: | ---: |
| Wall time | 2.038 ± 0.624 s | 1.408 ± 0.354 s | 34.2% | 13/16 |
| CPU time | 1.900 ± 0.405 s | 1.333 ± 0.269 s | 34.6% | 14/16 |

Save the Phase 8 binary as `temp/phase12/baseline` before building the
candidate. Run the release contract before timing.

```sh
make benchmark-release
export LOGOS_BENCH_ROUNDS=2000
hyperfine --shell=none --warmup 2 --runs 7 \
  temp/phase12/baseline temp/benchmark-crystal temp/benchmark-rust/release/logos-rust-baseline
hyperfine --shell=none --warmup 2 --runs 7 \
  temp/benchmark-rust/release/logos-rust-baseline temp/benchmark-crystal temp/phase12/baseline
python3 benchmarks/compare_pairs.py temp/phase12/baseline temp/benchmark-crystal \
  --rounds 6000 --pairs 16 --output temp/phase12/paired.json
```

The red probe lacked a stable slot. The green test verifies late
registration and replacement priorities on an active lexer, including
callback payloads, skipped input, spans and EOF. The release contract
also matches the pinned Rust token stream. The scanner control is now
`temp/benchmark-matcher-only` and its count is part of the release gate.

## Resolved scanner table reads (Phase 13)

**Kept.** At baseline `60b1543`, the 2,000-round control measured
204.9 ± 10.8 ms for the Crystal matcher alone, 264.6 ± 39.6 ms for the
public Crystal lexer and 29.9 ± 3.1 ms for pinned Rust. Each result is the
mean ± SD of seven runs after two warmups on the Phase 8 machine.

The candidate validates byte classes and state indices during generation.
For a resolved single-winner DFA, it then emits unchecked reads of the
validated constant tables. Input byte access stays checked. Manifests
with deferred ties keep the general checked scanner. The red test failed
on the missing specialized emission. The green test compares both generated
scanners across all 256 byte values, every fixture offset, delayed
newline acceptance, UTF-8 prefixes and EOF.

Save `temp/benchmark-matcher-only` and `temp/benchmark-crystal` built from
`60b1543` as `temp/phase13/scanner-before` and
`temp/phase13/public-before`. Run the candidate's release contract, then
compare 12 alternating pairs at 6,000 rounds. Each process scans 132 MB
and reports 30 million tokens. Two warmups per binary precede each run set.

```sh
make benchmark-release
python3 benchmarks/compare_pairs.py temp/phase13/scanner-before temp/benchmark-matcher-only \
  --rounds 6000 --pairs 12 --output temp/phase13/scanner.json
python3 benchmarks/compare_pairs.py temp/phase13/public-before temp/benchmark-crystal \
  --rounds 6000 --pairs 12 --output temp/phase13/public.json
```

| Path and metric | Baseline mean ± SD | Candidate mean ± SD | Median paired reduction | Candidate wins |
| --- | ---: | ---: | ---: | ---: |
| Matcher wall time | 0.945 ± 0.022 s | 0.788 ± 0.031 s | 16.8% | 12/12 |
| Matcher CPU time | 0.886 ± 0.020 s | 0.740 ± 0.025 s | 16.4% | 12/12 |
| Public wall time | 1.394 ± 0.344 s | 1.149 ± 0.151 s | 15.5% | 10/12 |
| Public CPU time | 1.277 ± 0.260 s | 1.072 ± 0.129 s | 15.0% | 10/12 |

The pinned release stream and count contract passed. The next phase
measures the cost of recording acceptance on long tokens and tests
deferring pattern ID construction until a match is returned.

## Resolved acceptance bookkeeping (Phase 14)

**Rejected.** The candidate kept an integer winner index through the
resolved loop and constructed its checked `PatternID` at return. It passed
the pinned Rust release contract and the expanded red–green test. The
test covers a 1,024-byte accepted run followed by an incomplete longer
rule, a later acceptance at EOF, and a failed UTF-8 prefix.

Build the baseline emitter at `705b2d2` and the candidate against the same
timed benchmark sources. Both use Crystal 1.22.3 and the Phase 8 machine.
Each workload used two warmups per binary and 12 alternating pairs.
The default identifier is eight bytes with 6,000 rounds per process
(132 MB and 30 million tokens). The long workload uses a 256-byte
identifier and 500 rounds (135 MB and 2.5 million tokens).

| Workload and path | Baseline wall mean ± SD | Candidate wall mean ± SD | Median paired wall increase | Candidate wins |
| --- | ---: | ---: | ---: | ---: |
| Default, matcher | 0.558 ± 0.066 s | 0.869 ± 0.071 s | 54.5% | 0/12 |
| Default, public lexer | 0.758 ± 0.157 s | 1.107 ± 0.140 s | 52.9% | 0/12 |
| Long identifier, matcher | 0.413 ± 0.052 s | 0.448 ± 0.050 s | 8.1% | 1/12 |
| Long identifier, public lexer | 0.484 ± 0.065 s | 0.563 ± 0.123 s | 9.7% | 3/12 |

Median paired CPU time rose 60.6% and 53.4% for the default matcher
and public lexer, and 7.7% and 9.0% on long identifiers. The regression
held across both workloads. The measurements establish the effect of
the change without identifying which compiler or CPU behavior caused it.

The emitter returned to the Phase 13 implementation. The regression
coverage and the optional `LOGOS_BENCH_IDENTIFIER_BYTES` input are
retained. For a future experiment, save each baseline binary before
regenerating, run `make benchmark-release`, then use the same command
for the scanner and public lexer pairs:

```sh
python3 benchmarks/compare_pairs.py temp/phase14/public-before temp/benchmark-crystal \
  --rounds 6000 --pairs 12
LOGOS_BENCH_IDENTIFIER_BYTES=256 \
  python3 benchmarks/compare_pairs.py temp/phase14/public-before temp/benchmark-crystal \
  --rounds 500 --pairs 12
```

## Historical baselines

| Item | Branch | Commit | Status |
| --- | --- | --- | --- |
| Pre-resolved priorities | `main` | `da2ab30a68d2ec275490151e07e90337188a2611` | Includes the earlier benchmark winners below. |
| Compact prebuilt DFA and offset scanning | `performance-prebuild` | `d02f4a3` | Eliminated runtime DFA construction and remainder-string allocation. |
| Stable benchmark control and generated UTF-8 safety contract | `performance-prebuild` | `f6b9b6ad2fc382ce27c7775cd25da807c8194954` | Merged as a dependency of the first winner. |

## Rust comparison and diagnosis (2026-08-15)

The August target was **within 4x Rust runtime** for the identical benchmark
token set and source, measured on this machine in release mode. The baseline
was about **69x slower** in that historical comparison, so representation-only micro-optimizations are
not enough.

| Implementation | Command workload | Mean | Notes |
| --- | --- | --- | --- |
| Crystal `main` prebuilt matcher | 2,000 rounds, 7 runs | 1.907 s ± 0.108 s | `crystal build --release -Dprecompiled benchmarks/lexer_compare.cr` at `main` `ea47131`. |
| Rust Logos 0.16.1 | same source/rules, 2,000 rounds, 20 runs | 27.7 ms ± 12.8 ms | Temporary local harness using the checked-out `logos_rust` crate and `#[derive(Logos)]`. |

The ratio is 68.8x by means; even the most favorable observed run variance does
not approach the 4x target.

The structural difference is decisive: Rust's proc macro sees the enum and
emits a specialized state machine whose accepting states directly call the
appropriate generated leaf action. Its generator also emits byte-range forks,
256-entry jump tables where appropriate, and an unrolled self-loop fast path.
Crystal's external manifest generator emits a generic compact-table walker;
then every token returns a pattern-ID representation to `Logos.define`, which
performs generic matcher lookup, constructs per-call metadata arrays, chooses a
priority, and only then maps the ID to a variant. The next experiments must
remove that generic post-DFA work on the generated path, rather than only
changing how pattern IDs are stored.

## Winners merged into main

| Experiment | Branch | Exact experiment commit | Main merge commit | Runtime result |
| --- | --- | --- | --- | --- |
| Cache generated matcher source bytes | `codex/perf-cache-source-bytes` | `5ca35d98681dd7a7e341aa8aa0e8452e17e9e2e5` | `cbef751d444910a5d11bd33043d833d89d6fecfb` | `LOGOS_BENCH_ROUNDS=500`, 10 runs: 7.404 s mean vs 8.060 s baseline (8.1% faster); median 6.910 s vs 7.985 s (13.5% faster). Focused generated-matcher specs passed. |
| Cache lexer debug flags | `codex/perf-cache-debug-flags` | `b726f38cc19bff81f888eae4df8c8d07c5379c92` | `2550530462cc99394a072a094f6ce16f263be22d` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: 2.280 s mean vs 6.177 s current baseline (2.71x faster; 63.1% lower). Focused generated-matcher specs passed. |
| Allocation-free priority selection | `codex/perf-priority-loop-post-debug` | `ece0ab4bda216166247a9ce8d47c7673dacb099d` | `33cc9aa7c81e24c7d9f4b1c51c0ec323310e3c2e` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: 2.880 s mean vs 3.494 s current baseline (17.6% faster); median 2.984 s vs 3.469 s (14.0% faster). Generated-matcher, ambiguity, and priority specs passed. |
| Direct single-pattern generated match | `codex/perf-single-pattern-fastpath` | `ee79cff110a219bb912932982225d0479345e898` | `137ddc94aad517635a6e756aab8efeace5ea9aca` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: 2.165 s mean vs 2.465 s current baseline (12.2% faster); median 2.153 s vs 2.450 s (12.1% faster). Generated-matcher, ambiguity, and priority specs passed. |
| Direct dispatch for single generated matches | `codex/perf-direct-generated-dispatch` | `21f17e343b6c9f162e142addb95fc121ce2fcf76` | `9cf35cbb289065db8118f9fab5efbb006a2d32fc` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: 536.1 ms ± 51.7 ms vs 1.788 s ± 0.302 s baseline (3.33x faster). Generated-matcher, diagnostics, and edge-case specs passed (26 examples). |
| Lazy multi-pattern generated result array | `codex/perf-lazy-pattern-result-post-dispatch` | `1bc454629603e5e97e7675c7a5d105d92d0da4d1` | `c12c54e6270b87a63055b306279dfc76d0d27d96` | `LOGOS_BENCH_ROUNDS=2,000`, 5 runs: 2.748 s ± 0.271 s vs 4.134 s ± 0.275 s baseline (33.5% faster). Generated-matcher, diagnostics, and edge-case specs passed (26 examples). |
| Inline exactly two generated pattern IDs | `codex/perf-generated-lexer-result-path` | `df199bc011dfa63c6825c1c12f8769108570a75c` | `ecb49188e5c437e6b773759b1bfec1f0045e4297` | `LOGOS_BENCH_ROUNDS=2,000`, 5 runs: 1.006 s ± 0.099 s vs 1.100 s ± 0.043 s baseline (9.3% faster). Focused generated-matcher, diagnostics, and edge-case specs passed (26 examples). |
| Cache empty prefix-DFA array for generated matches | `codex/perf-cache-empty-prefix-dfas` | `563a8a960bd4250a26e04779361329b1585a1788` | `b5b7efb9093202c8a645655bf2c2c7d508ca53a9` | `LOGOS_BENCH_ROUNDS=2,000`, 5 runs: 543.0 ms ± 47.7 ms vs 632.1 ms ± 38.2 ms baseline (16.4% faster). Focused generated-matcher, diagnostics, and edge-case specs passed (26 examples). |
| Resolve accepting-state priorities during prebuild | `codex/perf-direct-generated-actions` | `c0af513615f0b8b4cc9c22d3950924dbb08c8fdf` | `da2ab30a68d2ec275490151e07e90337188a2611` | 2026-10-05, fresh Crystal release binaries, 2,000 rounds, 2 warmups, 7 runs: 620.9 ms ± 39.8 ms vs 1.159 s ± 0.165 s (46.4% less time). Reverse-order confirmation: 568.7 ms ± 24.3 ms vs 920.3 ms ± 47.5 ms (38.2% less time, 1.62x throughput). Opt-in resolved priorities return a single winning pattern ID, eliminating multi-match priority/metadata allocation. |

### Pre-resolved priority verification (2026-10-05)

- `crystal spec -Dcodegen_library spec/logos/codegen_priority_spec.cr spec/logos/generated_matcher_spec.cr spec/logos/diagnostics_spec.cr spec/logos/edgecase_spec.cr`: 28 examples passed.
- `crystal run benchmarks/prebuild_contract.cr`: generated/runtime token names,
  spans, whitespace skips, errors, longest matches, and end-of-input agree.
- `make format` and `make lint`: passed.
- `make test`: 240 examples, eight failures in legacy `spec/regex/automata/dfa_spec.cr`.
  Running that file on unchanged baseline main reproduced all eight failures;
  these are not introduced by the experiment.
- Release commands: `CRYSTAL_CACHE_DIR=/private/tmp/logos-oct-cache crystal build --release -Dprecompiled benchmarks/lexer_compare.cr -o /private/tmp/logos-resolved-actions`,
  with baseline built identically from `a4ae684` into `/private/tmp/logos-main-oct`.
- Timing: `hyperfine --warmup 2 --runs 7 'LOGOS_BENCH_ROUNDS=2000 /private/tmp/logos-main-oct' 'LOGOS_BENCH_ROUNDS=2000 /private/tmp/logos-resolved-actions'`, then repeat in reverse order.
- No new Rust ratio is claimed: the August Rust measurements are not a current
  comparison under the October compiler/system conditions.
- Beads commands could not create a task: the resolved `.beads` directory has
  no usable database. The committed ledger tracks this experiment.

## Active experiments

No active experiment. The next experiment must start from the documented baseline on its own branch.

## Rejected experiments

| Experiment | Branch | Commit | Result | Disposition |
| --- | --- | --- | --- | --- |
| Enum-level cached metadata arrays | pre-ledger `performance-prebuild` | no commit | 101.4 ms mean, slower than the prior generated baseline; also increased compile cost. | Reverted. |
| Cached accept-state pattern-ID arrays | pre-ledger `performance-prebuild` | no commit | 200.0 ms mean, 73.1 ms best; worse startup/cache behavior. | Reverted. |
| Allocation-free generic priority selection | pre-ledger `performance-prebuild` | no commit | Side-by-side control was 1.66x faster than the change. | Reverted. |
| Direct pattern-ID matcher result | pre-ledger `performance-prebuild` | no commit | About 136.8 ms mean versus the prior offset-generated result around 32–36 ms. | Reverted. |
| Capacity-two array, short harness | pre-ledger `performance-prebuild` | no commit | 1.05x nominal improvement with ±0.73 uncertainty; best run regressed. | Re-run under the stable harness as the active isolated experiment. |
| Pattern-ID capacity, long harness | `codex/perf-pattern-id-capacity` | `6a1e048adbb0b22537d454f95f735838aa2f1fdb` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: baseline 5.986 s mean (min 5.235 s); capacity-two 6.268 s mean (min 5.489 s), 4.7% slower. Focused generated-matcher specs passed. | Rejected; branch intentionally not merged. |
| Compact UInt8 state tables, long harness | `codex/perf-compact-u8-tables` | `b63baca8c6f4835fbb7ebebbd7e9c19b91c0761a` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: baseline 6.083 s mean (min 5.638 s); UInt8 tables 6.442 s mean (min 5.670 s), 5.9% slower. Focused generated-matcher specs passed. | Rejected; branch intentionally not merged. |
| Full-byte transition table, long harness | `codex/perf-full-byte-transition-table` | `47512238722a5faafc3b69293a8c3b36f74b2538` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: baseline 7.291 s mean (σ 0.688 s); full-byte table 7.249 s mean (σ 0.242 s), 0.6% faster and not significant. Focused generated-matcher specs passed. | Rejected as runtime-flat; branch intentionally not merged. |
| Sparse direct state dispatch, long harness | `codex/perf-sparse-direct-dispatch` | `47c9a0dce23ee1603c54f0003a717ed2be54d1f9` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: baseline 6.242 s mean (min 5.663 s); direct dispatch 9.264 s mean (min 6.409 s), 48% slower. Focused generated-matcher specs passed. | Rejected; branch intentionally not merged. |
| Enum metadata constants | `codex/perf-generated-metadata-constants` | `58d2b3d94c558b72f18a0583202d79cfa30d4bcd` | Red compile failed: Crystal rejects enum array constants (`invalid constant value`). The marker commit intentionally contains no invalid source. | Rejected before measurement; branch intentionally not merged. |
| Elide generated empty prefix-DFA allocation | `codex/perf-elide-generated-empty-prefix` | `7b1137deda708aacdb8575af04e25d8514d9b4cd` | `LOGOS_BENCH_ROUNDS=500`, 5 runs against the cached-byte winner: 6.719 s mean vs 6.766 s (0.7% nominal); median regressed, 6.759 s vs 6.741 s. Focused generated-matcher specs passed. | Rejected as runtime-flat; branch intentionally not merged. |
| Lazily allocate multi-pattern result arrays | `codex/perf-lazy-multi-pattern-array` | `40791c2ec26e2776e6a11e2f09f4a8757dfd5afd` | `LOGOS_BENCH_ROUNDS=500`, 5 runs: 1.688 s mean vs 1.720 s baseline (1.9% nominal); median 1.684 s vs 1.713 s, within machine variance. Generated-matcher, diagnostics, and edge-case specs passed (26 examples). | Rejected as runtime-flat; branch intentionally not merged. |
| Tuple fast path for exactly two generated pattern IDs | `codex/perf-two-pattern-fastpath` | `41845bb60e71de09ea659499fa3660f66a6225ee` | Initial 500-round run suggested 1.091 s vs 1.197 s (8.9% faster), but the longer confirmation at 2,000 rounds measured 3.172 s ± 0.459 s vs 1.907 s ± 0.108 s baseline (66.3% slower). Generated-matcher, diagnostics, and edge-case specs passed (27 examples). | Rejected: the longer benchmark disproved the initial noisy result; branch intentionally not merged. |
| Per-state generated transition tables | `codex/perf-generated-state-dispatch` | `14a9078427dfc38d8b98849af24ffc16ebc3f6cb` | Initial 500-round run: 503.9 ms ± 53.5 ms vs 580.1 ms ± 61.8 ms (15.1% faster); required 2,000-round confirmation: 2.873 s ± 0.464 s vs 2.827 s ± 0.447 s (1.6% slower). Focused generated-matcher, diagnostics, and edge-case specs passed (26 examples). | Rejected as runtime-flat after the longer confirmation; branch intentionally not merged. |
| Cache generated matcher registry lookup | `codex/perf-cache-generated-matcher` | `651c5019ba8a72bd3be44585827255951d54719d` | Initial 500-round run: 350.6 ms ± 42.8 ms vs 521.1 ms ± 72.4 ms (48.6% faster); required 2,000-round confirmation: 1.441 s ± 0.324 s vs 1.431 s ± 0.256 s (0.7% slower). Focused generated-matcher, diagnostics, and edge-case specs passed (26 examples). | Rejected as runtime-flat after the longer confirmation; branch intentionally not merged. |
| Direct static call to precompiled matcher | `codex/perf-static-precompiled-call` | `df406c1fe6a64748dc9f97a72469f556226ccffc` | `LOGOS_BENCH_ROUNDS=2,000`, 5 runs: 1.514 s ± 0.055 s vs 1.531 s ± 0.227 s baseline (1.1% nominal). Focused generated-matcher, diagnostics, and edge-case specs passed (26 examples). | Rejected as runtime-flat; branch intentionally not merged. |

## Runtime allocation review

Both declaration macros passed `Lexer#remainder` to the runtime DFA for
every match, including skips. On String input, `String#slice_unchecked`
constructs a String from the remaining bytes. With fixed-width tokens the
sum of the copied suffix lengths grows quadratically. Binary input already
uses a slice. The accepted change passes a checked view of the cached
source bytes to the existing byte matcher. The installed shard's String
input constructor itself delegates storage to a byte slice. Pinned Rust
`logos_rust/src/lexer.rs` and `logos_rust/src/source.rs` borrow the suffix of a string.
This follows the allocation guidance in the
[Crystal 1.22 performance guide](https://crystal-lang.org/reference/1.22/guides/performance.html).

Build `benchmarks/runtime_remainder.cr` with
`crystal build --release benchmarks/runtime_remainder.cr -o temp/runtime-remainder`.
For the control, compile the same benchmark against the sources from
`1b3ceee`. Run each binary with an integer argument, e.g.
`temp/runtime-remainder 8000`. Each invocation warms matcher construction,
then times the public iterator over repeated words and skips and verifies
the consumed word bytes. The four output columns are input word count,
consumed word bytes, elapsed milliseconds, and allocated bytes during the scan.

Crystal 1.22.3 release builds, one discarded warmup pair and nine measured
pairs per size, alternating which binary ran first. Each cell is the median.

| Words (plus one skip each) | Control ms | Borrowed ms | Control allocated MB | Borrowed allocated MB |
| ---: | ---: | ---: | ---: | ---: |
| 4,000 | 13.02 | 6.22 | 49.47 | 16.90 |
| 8,000 | 50.72 | 19.43 | 162.54 | 33.80 |
| 16,000 | 175.80 | 41.06 | 580.68 | 67.59 |

At 16,000 words, this runtime workload used 88.4% fewer allocated bytes and
76.6% less elapsed time. The benchmark isolates successful matches and skips
on String input. Error recovery and prebuilt scanning have separate paths.

Two additional allocation candidates emerged from the review (Phase 16 covers the first):

- Both macros request the remaining String on the error path. Measure streams
  of invalid characters and partial matches, varying total input length.
  Compare runtime and generated matchers and check the exact error callback,
  UTF-8 boundaries and binary spans.
- Each runtime PikeVM candidate verification calls `create_cache`, which
  allocates two active-state sets and a stack. Profile allocations on valid
  input after the suffix fix. Compare lexer-owned cache reuse on single and
  overlapping rules, accounting for clone, morph and reentrant callbacks.

## Phase 15. Resolved scanner EOF handling

Baseline `bca396e`, same-machine Crystal 1.22.3 release builds. The candidate
moved the EOF transition after the resolved scanner's byte loop and retained
checked input reads and delayed acceptance. Both builds passed the release
contract against vendored Logos v0.16.1 (`c7d40fa`). The focused differential
spec covered all byte values plus exact EOF, failed prefix and offset cases.

| Workload | Path | Baseline wall s, mean ± SD | Candidate wall s, mean ± SD | Median paired wall change | Candidate wall wins | Median paired CPU change |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Default | Public lexer | 1.328 ± 0.356 | 1.294 ± 0.301 | −4.5% | 7/12 | −1.0% |
| Default | Scanner | 1.026 ± 0.250 | 1.014 ± 0.204 | −1.9% | 7/12 | −0.2% |
| 256-byte identifier | Public lexer | 0.986 ± 0.088 | 1.105 ± 0.075 | +14.3% | 2/12 | +14.2% |
| 256-byte identifier | Scanner | 1.072 ± 0.120 | 1.253 ± 0.139 | +17.7% | 1/12 | +17.4% |

For each build run `make benchmark-release` and save both executables.
Compare each before/after executable pair with
`python3 benchmarks/compare_pairs.py BEFORE AFTER --rounds 6000 --pairs 12`.
For long identifiers set `LOGOS_BENCH_IDENTIFIER_BYTES=256` and use 500
rounds. Each comparison warms both binaries twice and alternates their order.
Reject the candidate. The default workload showed little CPU difference
and both long-input paths took more CPU in all twelve pairs.

## Phase 16. Error recovery allocations

Baseline `db76cd3`. Both macros previously constructed a remaining String
while recovering from each miss. For adjacent errors, the sum of those
suffix lengths grows quadratically. The candidate reads a byte view and
applies the failed-prefix boundary to the original source. This follows
the absolute boundary operation in pinned `logos_rust/src/lexer.rs`.

Run `make benchmark-release` to generate the strict matcher. Build the same
`benchmarks/error_recovery.cr` against each revision with
`crystal build --release benchmarks/error_recovery.cr -o temp/error-recovery`.
Run `temp/error-recovery runtime 16000` or `temp/error-recovery generated 16000`.
Each process warms its matcher and verifies every error and two-byte span.
The measured interval excludes input construction and warmup. Reported memory
is the change in GC allocated bytes during the scan, not peak memory.

Crystal 1.22.3 release builds. Each row shows medians across nine measured
pairs after one discarded pair, alternating the order of the two binaries.

| Errors | Path | Baseline ms | Borrowed ms | Baseline allocated bytes | Borrowed allocated bytes |
| ---: | --- | ---: | ---: | ---: | ---: |
| 4,000 | Runtime | 16.86 | 0.56 | 16,523,360 | 253,616 |
| 4,000 | Generated | 15.67 | 0.11 | 16,274,976 | 64 |
| 8,000 | Runtime | 58.04 | 0.96 | 64,867,600 | 510,928 |
| 8,000 | Generated | 51.09 | 0.21 | 64,363,072 | 64 |
| 16,000 | Runtime | 188.31 | 1.66 | 257,556,800 | 1,024,016 |
| 16,000 | Generated | 347.68 | 0.43 | 256,539,984 | 64 |

Keep the change. Doubling the error count approximately doubled runtime
allocations with borrowed input. The generated scanner allocated 64 bytes
at each size. These results cover consecutive two-byte errors on String
input. The binary and custom-callback paths have behavioral coverage.

## Phase 17. Runtime PikeVM cache reuse

The previous runtime path called `vm.create_cache` for every exact-prefix
candidate in both macros. The installed PikeVM initializes two active-state
sets, slot tables and a stack per cache. Its search entry point calls
`cache.setup_search` before each search. Reuse a cache with its originating
VM and keep ownership on the cursor. The pinned Rust lexer copies its
position when cloning or morphing. Crystal creates fresh verifier scratch
for the destination as needed.

Compile the same harness against `851d250` and the candidate using
`crystal build --release benchmarks/runtime_prefix.cr -o temp/runtime-prefix`.
Run `temp/runtime-prefix MODE 16000` with `single`, `overlap` and `short`.
Each run warms compilation of the rules, then checks the exact token and span
after each match. Single and overlap use one cursor. Short uses 16,000 live
single-token cursors. Cursor construction is outside the timed interval.
Crystal 1.22.3, one warmup pair and nine measured pairs per workload,
alternating order. Values below are medians.

| Workload | Baseline ms | Reuse ms | Baseline allocated bytes | Reuse allocated bytes |
| --- | ---: | ---: | ---: | ---: |
| Single candidate | 53.47 | 13.90 | 28,674,480 | 6,652,416 |
| Two overlapping candidates | 84.26 | 22.44 | 55,813,200 | 11,776,944 |
| One token per cursor | 28.95 | 28.90 | 28,671,792 | 28,671,792 |

The cursor instance grew from 48 to 56 bytes on this build. A first match
that spans the remaining source leaves the cache map unallocated. The median
change in GC heap bytes in use across the scan and full collection was
−45,056 bytes on both single-token controls. This process-wide measure
includes collection noise. For a cursor scanning `xx`, the two caches retained
after the first token reported 1,088 bytes of PikeVM scratch in total,
excluding object and hash overhead. Longer-lived cursors can retain scratch
for each distinct rule encountered until the cursor is collected.

## Phase 18. Runtime winner selection

Baseline `23f6315`, Crystal 1.22.3. Both runtime declarations now choose the
winner while verifying DFA candidates. Ties at the current highest priority
share the existing ambiguity check. The pinned Rust graph selects the
highest-priority accepting leaves in `logos_rust/logos-codegen/src/graph/mod.rs`.
Crystal preserves its documented declaration-order fallback for implicit
ties between distinct variants.

Build the same `benchmarks/runtime_winner.cr` at each revision with
`crystal build --release benchmarks/runtime_winner.cr -o temp/runtime-winner`.
Run `temp/runtime-winner API MODE 32000` using `dsl` or `annotated` and
`single`, `overlap` or `tie`. Each process warms the matcher and verifies
every emitted token and byte span. Values are medians from nine alternating
pairs after one discarded pair. Tests and timings ran on a busy shared machine.
Other processes could affect elapsed times. MB denotes decimal megabytes allocated.

| API | Candidates | Baseline ms | Winner ms | Baseline MB | Winner MB |
| --- | --- | ---: | ---: | ---: | ---: |
| DSL | Single | 9.05 | 8.19 | 13.31 | 11.77 |
| DSL | Overlap | 14.83 | 15.50 | 23.55 | 22.01 |
| DSL | Tie | 19.67 | 17.66 | 26.62 | 25.09 |
| Annotated | Single | 13.19 | 10.39 | 14.85 | 11.77 |
| Annotated | Overlap | 24.24 | 20.92 | 25.09 | 22.01 |
| Annotated | Tie | 34.12 | 31.62 | 26.63 | 25.09 |

The DSL overlap timing warranted a longer comparison. At 320,000 tokens,
ten alternating pairs after two warmup pairs measured 138.49 ms baseline
and 138.34 ms candidate. Median paired time rose 0.3%, with five wins in ten
pairs. Keep the change for the allocation reduction across all six cases
and lower median time in the other five.

## Phase 19. Generated winner-to-action dispatch

Baseline `aab3d95`, Crystal 1.22.3. The candidate combined the resolved
winner-to-variant lookup with the generated callback case. The dispatch
probe counted two pattern ID lookups on the baseline and one on the
candidate. Both passed the callback contract with the same payloads, errors,
and spans as the runtime path and pinned Rust v0.16.1 (`c7d40fa`).
The pinned Rust `generator/leaf.rs` emits the callback action with its leaf.

Build the callback workload at each revision with the same harness:

```sh
mkdir -p temp
crystal eval 'require "./benchmarks/generated_callbacks"; ActionBenchmarkToken.write_prebuild_manifest(STDOUT, resolve_priorities: true)' > temp/action_benchmark.json
make prebuild MANIFEST=temp/action_benchmark.json OUT=temp/generated_action_benchmark_token.cr
crystal build --release -Daction_benchmark benchmarks/generated_callbacks.cr -o temp/action-benchmark
temp/action-benchmark --contract
LOGOS_BENCH_ROUNDS=1600 temp/action-benchmark
cargo test --locked --release --manifest-path benchmarks/rust/Cargo.toml --test callback_stream
```

Use 1,600 rounds of 1,000 repetitions for the callback workload. Each process
checks the token and payload sum. The plain control uses
`benchmarks/compare_pairs.py` with 4,000 rounds. Both comparisons used twelve
alternating pairs after two warmups per executable on the busy shared machine.

| Workload | Paired median wall change | Wall wins | Paired median CPU change | CPU wins |
| --- | ---: | ---: | ---: | ---: |
| Typed callbacks and skip callbacks | +0.3% | 6/12 | +0.2% | 6/12 |
| Plain lexer | −1.5% | 9/12 | −2.7% | 8/12 |

The callback build grew from 2,163,128 to 2,163,752 bytes. Its Mach-O
`__text` section grew from 1,631,220 to 1,631,588 bytes. Reject the candidate
because the callback workload had no repeatable timing benefit. Retain the
callback benchmark, exact Crystal and Rust stream contracts, and the existing
macro implementation.

## Phase 20. Generated DFA self-loop fast path

Baseline `cefa219`, Crystal 1.22.3. The pinned Rust generator in
`logos_rust/logos-codegen/src/generator/fast_loop.rs` checks a full block
before running unrolled byte membership tests. The Crystal candidate
emitted a UInt64 class mask for each live DFA row with a self-loop, for
resolved tables with at most 64 classes. After a byte transitioned back
to the same state, it tested four checked bytes at a time. If any class
exited the row, the ordinary scanner processed that block. The loop recorded
the delayed winner at the last consumed position. The generic scanner
remained the differential control.

Build each revision with `make benchmark-release`. Save the public and
scanner-only executables, then run `benchmarks/compare_pairs.py` with
`--rounds 6000 --pairs 12` for the default input. For the second workload use
`LOGOS_BENCH_IDENTIFIER_BYTES=256` and `--rounds 500 --pairs 12`.
Each comparison used two warmups per executable on the busy shared machine.
Wall and CPU results agreed on direction for both workloads.

| Workload | Path | Baseline wall s, mean ± SD | Candidate wall s, mean ± SD | Median paired wall change | Wall wins | Median paired CPU change |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Default | Public lexer | 1.759 ± 0.168 | 2.005 ± 0.223 | +15.3% | 1/12 | +14.1% |
| Default | Scanner | 1.190 ± 0.095 | 1.366 ± 0.087 | +15.0% | 1/12 | +14.5% |
| 256-byte identifier | Public lexer | 0.788 ± 0.052 | 0.259 ± 0.019 | −67.3% | 12/12 | −67.1% |
| 256-byte identifier | Scanner | 0.706 ± 0.011 | 0.221 ± 0.006 | −68.6% | 12/12 | −68.9% |

The Mach-O `__text` section grew by 508 bytes in the public lexer and
484 bytes in the scanner. Both builds passed the pinned Rust release
contract and the expanded differential specs. Reject unconditional entry
because of the default-workload regression. Keep the boundary coverage and
test delayed entry as a separate phase.

## Phase 21. Long-run self-loop specialization

Baseline `80b84b8`, Crystal 1.22.3. The candidate reused the Phase 20
four-byte loop with one entry condition. At least 16 bytes of the current
token must already have been consumed when the scanner observes a self-loop.
Both versions passed the expanded differential checks and the pinned Rust
release contract, including a mixed-length span stream. The Rust reference
is `logos_rust/logos-codegen/src/generator/fast_loop.rs` at `c7d40fa`.

Build the baseline and candidate with `make benchmark-release`, using the
same benchmark inputs on both. Compare each pair of public and scanner
executables with `benchmarks/compare_pairs.py --pairs 12`. Use 6,000 rounds
for default input, 500 rounds with `LOGOS_BENCH_IDENTIFIER_BYTES=256`, and
1,000 rounds with `LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256`. Mixed input
alternates the original eight-byte identifier with the 256-byte identifier,
keeping 1,000 lines and 5,000 emitted tokens per round. Each comparison
used two warmups per executable. Wall and CPU directions agreed on the
shared machine.

| Workload | Path | Baseline wall s, mean ± SD | Candidate wall s, mean ± SD | Median paired wall change | Wall wins | Median paired CPU change |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Default | Public lexer | 0.582 ± 0.004 | 0.661 ± 0.005 | +13.7% | 0/12 | +13.7% |
| Default | Scanner | 0.456 ± 0.002 | 0.549 ± 0.003 | +20.3% | 0/12 | +20.4% |
| 256-byte identifier | Public lexer | 0.392 ± 0.002 | 0.140 ± 0.001 | −64.4% | 12/12 | −64.6% |
| 256-byte identifier | Scanner | 0.378 ± 0.005 | 0.128 ± 0.001 | −66.3% | 12/12 | −66.5% |
| Alternating lengths | Public lexer | 0.448 ± 0.002 | 0.203 ± 0.005 | −55.0% | 12/12 | −55.1% |
| Alternating lengths | Scanner | 0.425 ± 0.024 | 0.190 ± 0.026 | −57.3% | 12/12 | −57.4% |

The Mach-O `__text` section grew by 484 bytes in the public lexer and
460 bytes in the scanner. Reject the guard because the default input
regressed in every pair despite taking the normal scan path. Retain the
mixed workload and expand the release and differential contracts.

### Phases 20 and 21 lower-load rerun

Rebuilt the baseline, unconditional loop, and 16-byte delayed loop with
the same harness on November 19, 2026. Each measured round ran all three
binaries. Each of their six execution orders ran twice, after two warmups
per binary. Builds finished before timing. Round counts, identifier widths,
and token count validation matched the initial Phase 21 comparisons.

| Workload | Path | Fresh baseline wall s, mean ± SD | Phase 20 mean wall s | Phase 20 paired change | Phase 21 mean wall s | Phase 21 paired change |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Default | Public lexer | 0.578 ± 0.002 | 0.631 | +9.3% | 0.658 | +13.8% |
| Default | Scanner | 0.457 ± 0.011 | 0.529 | +16.4% | 0.545 | +20.0% |
| 256-byte identifier | Public lexer | 0.391 ± 0.002 | 0.109 | −72.1% | 0.139 | −64.6% |
| 256-byte identifier | Scanner | 0.376 ± 0.001 | 0.099 | −73.7% | 0.128 | −66.1% |
| Alternating lengths | Public lexer | 0.448 ± 0.002 | 0.166 | −63.0% | 0.202 | −55.1% |
| Alternating lengths | Scanner | 0.417 ± 0.002 | 0.149 | −64.9% | 0.178 | −57.2% |

Both candidates lost every default wall and CPU comparison and won every
long and mixed comparison. The unconditional loop was faster than delayed
entry in every workload by median paired ratio to baseline. The lower-load
results confirm keeping the existing generator for the default workload.

## Phase 22. Matched vendor workloads and feasibility control

Baseline Logos `1ab47c2`, vendored Rust Logos v0.16.1 (`c7d40fa`),
Crystal 1.22.3 / LLVM 23.1.6 and rustc 1.100.0 on arm64 macOS.
The old release binaries failed the new input contract. Each default
binary printed the token count when asked for input. The checked-in
harness now compares the actual input bytes in each mode, checks the
expected size (22,000, 270,000 or 146,000 bytes), and validates 5,000
emitted tokens per round. Both public consumers also agree on a rolling
UInt64 checksum of token identity or error, start and exclusive end over
each workload and over the exact span fixtures.

Build with `make benchmark-release`. Compare as follows from the repo root:

```sh
rust=temp/benchmark-rust/release/logos-rust-baseline
crystal=temp/benchmark-crystal
python3 benchmarks/compare_pairs.py "$rust" "$crystal" --rounds 6000 --pairs 12
LOGOS_BENCH_IDENTIFIER_BYTES=256 python3 benchmarks/compare_pairs.py "$rust" "$crystal" --rounds 500 --pairs 12
LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256 python3 benchmarks/compare_pairs.py "$rust" "$crystal" --rounds 1000 --pairs 12
```

Repeat each command with `--checksum`. Start each workload with both width
variables unset and apply only the indicated override. For longer confirmation
use 60,000, 11,000 and 18,000 rounds respectively and four alternating pairs
after two warmups. The timer includes process startup and input construction.

The scratch scanner recognizes this grammar directly over bytes using scalar
ASCII tests for identifiers, digits and whitespace, direct checks for
punctuation, and a keyword check after the identifier ends. It returns the
same pattern IDs through the registered matcher signature. The public lexer,
cursor checks, skip handling, iterator and timed consumers are shared. The
control also passed the release span and error fixtures against pinned Rust
and the runtime oracle. Its public binary had 1,625,332 bytes of Mach-O
`__text` versus 1,625,992 for the generated baseline.

Times below are warm mean seconds and ratios are medians of paired wall or process CPU times.

| Input | Consumer | Rust s | Generated s | Generated/Rust wall | CPU | Hand-written public s | Hand-written/Rust wall |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Default | count | 0.077 | 0.577 | 7.46× | 7.58× | 0.388 | 5.04× |
| Default | checksum | 0.136 | 0.601 | 4.40× | 4.45× | 0.430 | 3.12× |
| Long | count | 0.030 | 0.387 | 12.91× | 13.48× | 0.103 | 3.43× |
| Long | checksum | 0.033 | 0.389 | 11.73× | 12.18× | 0.105 | 3.18× |
| Mixed | count | 0.037 | 0.446 | 11.83× | 12.27× | 0.137 | 3.73× |
| Mixed | checksum | 0.043 | 0.449 | 10.35× | 10.64× | 0.143 | 3.28× |

| Input | Extended generated/Rust count | Extended generated/Rust checksum | Generated scanner s | Hand-written scanner s | Hand-written/generated scanner |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default | 7.59× | 4.68× | 0.453 | 0.201 | 44.5% |
| Long | 14.17× | 12.74× | 0.376 | 0.088 | 23.1% |
| Mixed | 12.69× | 12.08× | 0.404 | 0.103 | 25.4% |

### Where time went

Two-second macOS `sample` profiles of the release count consumer yielded
the following percentages of main-thread samples at the top of each stack.
The lexer column includes inlined action handling. Samples do not isolate
each action within that function.

| Workload and scanner | Samples | Matcher | Token lex method | Cursor bump | Caller |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default, generated | 1,443 | 65.2% | 25.6% | 5.1% | 4.1% |
| Default, hand-written | 1,394 | 43.7% | 45.8% | 6.8% | 3.5% |
| Long, generated | 1,654 | 95.8% | 3.1% | 0.5% | 0.6% |
| Long, hand-written | 1,589 | 79.5% | 15.7% | 2.0% | 2.8% |

The arm64 disassembly shows dependent class, transition and winner loads
plus checked index arithmetic in the generated loop. The scalar control's
identifier loop tests bytes directly. Its public lex method still contains
an indirect call to the registered matcher and a call to checked bump.
A sample in that method alone does not attribute cost to either call.

**Decision.** Keep the matched benchmark. Consuming spans and token values
narrows the gap most on short input. The scalar scanner improves each
workload, but the public lexer exceeds twice Rust's time on all three.
Prioritize a state-local bulk identifier loop (Phase 23). Its scalar loop
control must also be measured on default input, where dispatch and skips
consume a larger share. Follow with proven terminal returns and a separate
public-path experiment. Cursor bump alone accounted for 5% of default
generated samples. The result supplies no prerequisite change for either
regex shard.

The release builds completed before the paired runs. Raw pairs, individual
wall and CPU standard deviations, profiler captures, arm64 disassembly and
the scratch scanner are under `temp/phase22/` on the measurement machine.
The checked-in release harness reproduces the generated and Rust rows.

## Phase 23. State-local loops for repeating byte classes

Baseline `af1cabd`, Crystal 1.22.3 on arm64 macOS, Rust Logos v0.16.1
(`c7d40fa`). The resolved generator inspects states reached by one byte from
the start. An eligible entry and its repeating successor have identical
byte transitions. Both EOF exits confirm the same winner. Every nonmember
transitions to a state confirming that winner with no later acceptance.
This proves the exact token width at the first nonmember, including when
the run reaches EOF. Other prefixes and unresolved winners use the existing
scanner. No runtime regex engine or public lexer API changed.

The scalar control generates a byte-membership row for each eligible run
and checks one byte at a time. The selected four-byte loop follows the
vendored generator's block and tail strategy. On arm64 the inlined block
has a length check for the group, loads input and membership bytes, and
branches on each exit lane. It avoids the dependent per-byte DFA transition
and winner loads inside the run. The benchmark grammar specializes the
ordinary identifier, whitespace and digit entries. A possible keyword
prefix still follows the checked transition logic.

| Workload | Consumer | Scalar / baseline | Four-byte / scalar | Four-byte / baseline | Four-byte / Rust |
| --- | --- | ---: | ---: | ---: | ---: |
| Default | count | -29.8% | -4.6% | -34.3% | 4.93× |
| Default | checksum | -29.3% | -5.3% | -33.5% | 2.84× |
| Long | count | -79.4% | -26.9% | -84.8% | 1.96× |
| Long | checksum | -79.0% | -27.1% | -84.5% | 1.81× |
| Mixed | count | -73.8% | -16.6% | -79.4% | 2.48× |
| Mixed | checksum | -73.2% | -17.3% | -78.8% | 2.20× |

Percentages are changes in median paired public wall time. Negative is
faster. The first three comparisons used the same pooled release binaries
and separate alternating pairs for each comparison. Rust comparisons use
the pinned release/LTO harness. Run `make benchmark-release` at each
revision, save the public executables, and use
`python3 benchmarks/compare_pairs.py BASE CANDIDATE --pairs 12 --rounds N`
with and without `--checksum`. N is 6,000 by default, 500 for
`LOGOS_BENCH_IDENTIFIER_BYTES=256`, and 1,000 for
`LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256`. Each binary warms up twice.
Raw wall and CPU samples and disassembly are in `temp/phase23/`.

With longer samples (60,000 / 11,000 / 18,000 rounds, four alternating
pairs after two warmups), the same public binary measured as follows.
Times are mean wall seconds. Ratios are medians of paired times.

| Input | Consumer | Rust s | Crystal s | Crystal/Rust wall | Crystal/Rust CPU |
| --- | --- | ---: | ---: | ---: | ---: |
| Default | count | 0.742 | 3.743 | 5.09× | 5.11× |
| Default | checksum | 1.490 | 4.172 | 2.87× | 2.88× |
| Long | count | 0.687 | 1.336 | 1.96× | 1.96× |
| Long | checksum | 0.670 | 1.242 | 1.84× | 1.84× |
| Mixed | count | 0.620 | 1.565 | 2.52× | 2.53× |
| Mixed | checksum | 0.731 | 1.629 | 2.23× | 2.24× |

The benchmark public binary's Mach-O text section grew from 1,625,992
bytes to 1,626,504 (scalar) and 1,626,996 (four-byte). As a second grammar
size check, prebuilding the token declarations from `examples/json.cr`
grew generated source from 203,051 to 205,499 bytes and executable text
from 1,728,436 to 1,728,836. Both JSON builds emitted five tokens for
`{"a": 2}`. Only the benchmark grammar was timed.

**Decision.** Ship the four-byte version. Its improvement over the scalar
control held for both consumers on every primary workload. The default and
mixed workloads still exceed the two-times-Rust budget. Keep the table
walker for ineligible runs and use this version as the baseline for
short-token early returns.

## Phase 24. One-byte terminal returns

Baseline `ee3c5ba`, Crystal 1.22.3 on arm64 macOS, vendored Rust Logos
v0.16.1 (`c7d40fa`). Rust's `Graph::new` marks early acceptance when the
children agree on a leaf. Crystal's candidate specializes the first byte of
a resolved matcher only if EOI confirms a winner and every byte successor
confirms the same winner with no possible later acceptance. It uses the
existing entry dispatch and adds no membership row for these tokens.

The release benchmark specializes both `=` and `;`. Declaring `==`
alongside `=` preserves the general path for the shared prefix.
The differential fixture compares widths, winners, misses and EOF at all
54,321 offsets of the 11,111 byte strings of length zero through four over
ten representative bytes. It includes a keyword/identifier tie, a
two-byte UTF-8 literal, a binary literal, and an EOF-only rule. The
existing release oracle also checks exact public spans against Rust.

A replay of the generated tables and entry dispatch on the default round
counted 11,000 general DFA iterations before and 5,000 after. Each of the
2,000 punctuation tokens saved three transitions. The release binary's
Mach-O text section grew by 64 bytes (1,626,996 to 1,627,060).

| Input | Consumer | Phase 23 mean s | Phase 24 mean s | Paired wall change | Wall wins | Paired CPU change | Extended Crystal/Rust |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Default | count | 0.445 | 0.404 | -9.8% | 12/12 | -9.5% | 4.59× |
| Default | checksum | 0.396 | 0.390 | -1.5% | 10/12 | -1.5% | 2.96× |
| Long | count | 0.059 | 0.056 | -3.9% | 12/12 | -4.0% | 1.93× |
| Long | checksum | 0.060 | 0.063 | -1.4% | 10/12 | -1.3% | 1.81× |
| Mixed | count | 0.094 | 0.088 | -6.2% | 12/12 | -6.3% | 2.40× |
| Mixed | checksum | 0.096 | 0.096 | -1.0% | 10/12 | -1.2% | 2.18× |

Build with `make benchmark-release` on both revisions. Use
`benchmarks/compare_pairs.py BASE CANDIDATE --pairs 12 --rounds N` via
Python, with and without `--checksum`. Use 6,000 rounds on default input,
500 with `LOGOS_BENCH_IDENTIFIER_BYTES=256` and 1,000 with
`LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256`. The Rust comparison used four
alternating pairs with 60,000, 11,000 and 18,000 rounds. All series had two
warmups per executable. Raw paired wall and process CPU samples are in
`temp/phase24/`.

A second Phase 23/24 comparison used eight alternating pairs at 24,000
default rounds, 4,500 long and 6,000 mixed. Changes below are paired
medians. The short long-input checksum series included a slow candidate
sample, which affected its arithmetic mean.

| Input | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: |
| Default | -9.8% | -9.7% | -2.0% | -1.5% |
| Long | -4.4% | -4.7% | -1.4% | -1.4% |
| Mixed | -6.5% | -7.2% | -2.4% | -1.8% |

**Decision.** Keep the terminal shortcut. Count throughput improved across
all three workloads. The smaller checksum gains make that consumer an
important control for the public-path work.

## Phase 25. Public dispatch for generated plain tokens and skips

Baseline `3f738e5`, Crystal 1.22.3 on arm64 macOS, Rust Logos v0.16.1
(`c7d40fa`). Two-second macOS release profiles gave these main-thread
top-of-stack samples on the default input.

| Consumer | Samples | Public lex method | Generated matcher | Checked bump |
| --- | ---: | ---: | ---: | ---: |
| Count | 1,526 | 765 (50%) | 542 (36%) | 102 (7%) |
| Token and span checksum | 1,589 | 756 (48%) | 500 (31%) | 102 (6%) |

The callback workload had 219 of 571 main-thread samples in the public
lex method, with additional samples in the matcher and numeric conversion.
Inlining groups multiple operations in that method. Arm64 disassembly showed
the single-winner path spilling match results and testing registration again
after the generated and runtime paths joined. The experiment isolates the
common action before that join. It preserves checked cursor movement.

The candidate calls the registered matcher once. For a single winning
callback-free rule it bumps the cursor and returns the token or skip directly.
The existing priority and callback logic receives the original match for all
other generated results. Debug output goes through the original handler.
The generated DFA and both regex shards stay at the Phase 24 baseline.

Across 100 warmed rounds the default consumer emitted 500,000 tokens and
allocated 8,256 bytes on both builds. The punctuation-only and spaced
punctuation controls allocated 4,096 and 8,192 bytes respectively on both
builds. The 300,000-token callback workload allocated about 6.41 MB on each.
These are GC allocation-counter deltas. The experiment targets dispatch time.

| Input | Consumer | Phase 24 mean s | Phase 25 mean s | Paired wall change | Wall wins | Paired CPU change | Extended Crystal/Rust |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Default | count | 0.342 | 0.326 | -4.3% | 12/12 | -4.5% | 4.26× |
| Default | checksum | 0.395 | 0.375 | -3.9% | 10/12 | -4.4% | 2.80× |
| Long | count | 0.056 | 0.054 | -3.9% | 12/12 | -3.3% | 1.81× |
| Long | checksum | 0.059 | 0.059 | -0.3% | 7/12 | -0.6% | 1.80× |
| Mixed | count | 0.087 | 0.083 | -3.9% | 12/12 | -4.0% | 2.27× |
| Mixed | checksum | 0.095 | 0.096 | +2.2% | 4/12 | +2.1% | 2.22× |

Use release binaries from `make benchmark-release` with
`python3 benchmarks/compare_pairs.py BASE CANDIDATE --rounds N --pairs 12`
and repeat with `--checksum`. The default, 256-byte and mixed 256-byte
workloads use 6,000, 500 and 1,000 rounds respectively as in Phase 24.
The extended Rust comparison used four alternating pairs at 60,000, 11,000
and 18,000 rounds. The second Crystal comparison used eight alternating
pairs at 24,000, 4,500 and 6,000 rounds after two warmups.

| Input | Confirmation count wall | Count CPU | Confirmation checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: |
| Default | -4.9% | -4.9% | -5.8% | -6.6% |
| Long | -2.8% | -3.1% | -1.5% | -1.5% |
| Mixed | -4.0% | -4.0% | +0.3% | +0.6% |

| Additional control | Paired wall | Paired CPU |
| --- | ---: | ---: |
| Generated typed and skip callbacks | -8.7% | -7.7% |
| 5,000 semicolons per round, checksum | -20.4% | -20.4% |
| 5,000 semicolons separated by spaces, checksum | -14.9% | -15.0% |

The callback series used 1,600 rounds of `benchmarks/generated_callbacks.cr`
built with `--release -Daction_benchmark`. Each round checks the payload
sum of 47,000. The punctuation controls used 2,400 rounds. All three used
two warmups and 12 alternating pairs. The candidate added 536 bytes of
Mach-O text to the plain binary and 460 bytes to the callback binary.
The Rust and Crystal callback stream contracts passed, including a skip
callback that moves the cursor, typed payloads, errors and byte spans.
A mutation that called the matcher again on fallback failed the new spec
at exactly the callback and miss offsets. Debug traces for a fixture with
plain tokens, skips and an error matched byte for byte.
Raw sample files, assembly and individual pairs are under `temp/phase25/`.

A third mixed checksum comparison at 8,000 rounds and 12 pairs gave
+0.1% median wall and CPU time, with six wins each. The initial +2.2%
wall regression diminished as samples grew. Treat this consumer as flat.
Without a registered matcher, six default rounds across 12 pairs gave
+0.2% wall and −0.3% CPU, including process startup.

**Decision.** Keep direct dispatch for callback-free generated winners.
Count time improved on every workload, and the default checksum and callback
controls improved. Long identifiers remain within 2× Rust on this grammar.

## Phase 26. Cross-grammar qualification

The shipped owned-string JSON lexer is the second grammar. All four Crystal
revisions used its current declaration, an identical resolved manifest, the
same installed shards and the same public consumer. Each round reads the
same in-memory 3,136 bytes from `examples/example.json` and emits 135 tokens,
including 47 owned strings and five floats. The Rust baseline uses the
token declaration from the pinned `logos_rust/examples/json.rs` and the
benchmark crate's release/LTO profile. Timed counts discard results.
Checksums consume tag, byte span and payload (raw string byte length,
number bits or boolean). An untimed contract compares full strings byte
for byte as well as all other fields.

The old count-only JSON control failed the new diagnostic contract. The
release gate checks an explicit stream for booleans, Unicode strings,
exponents and errors, compares the complete shipped fixture against Rust,
and checks empty input, failed prefixes, escapes and EOF. The binary-mode
gate is separate. the prebuilt differential specs check high-byte runs,
all exit bytes, terminal entries, invalid prefixes and nonzero offsets.
JSON itself takes a String.

The table control is `af1cabd`, the entry-run generator is `ee3c5ba`, terminal
returns are `3f738e5`, and public dispatch is `f26c77c`. Builds used Crystal
1.22.3, LLVM 23.1.6 and rustc 1.100.0 on arm64 macOS. Each historical
checkout supplied its own `src/`, including the generator and runtime. For
clean consumer build time the generated matcher was already on disk. Each
`crystal build --release benchmarks/json/lexer.cr` used a fresh empty
`CRYSTAL_CACHE_DIR` and two compiler workers. Times exclude generation,
dependency installation and Rust compilation. Endpoint builds ran three
times each. Times for intermediate revisions are single observations.

| Build | Generated bytes | Mach-O text bytes | Clean release build s | Count wall s | Checksum wall s | Count change vs previous | Checksum change vs previous |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| table | 203,051 | 1,742,256 | 45.3, 38.9, 38.4 | 0.350 | 0.349 | — | — |
| runs | 205,499 | 1,742,656 | 38.8 | 0.308 | 0.313 | -11.2% | -10.5% |
| terminals | 205,918 | 1,742,856 | 38.1 | 0.298 | 0.298 | -3.8% | -4.5% |
| dispatch | 205,918 | 1,744,440 | 39.0, 37.6, 38.7 | 0.295 | 0.296 | -1.3% | -0.8% |

| Consumer | Series | Current/table wall | Current/table CPU | Current/Rust wall | Current/Rust CPU | Rust mean s | Current mean s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| count | series | 0.849× | 0.835× | 5.144× | 6.175× | 0.058 | 0.295 |
| count | confirmation | 0.851× | 0.855× | 5.314× | 6.200× | 0.325 | 1.725 |
| checksum | series | 0.851× | 0.841× | 4.699× | 5.668× | 0.063 | 0.296 |
| checksum | confirmation | 0.850× | 0.860× | 4.929× | 5.755× | 0.359 | 1.767 |

The first series used ten measurements of all five binaries in rotated orders
and their reverses, at 30,000 scans per sample. The confirmation used the
table control, current Crystal and Rust at 180,000 scans per sample. The
three execution orders and their reverses ran once each. Two warmups per
binary preceded each series. Build and timing runs were sequential. Wall
means include process startup and a single file read per executable.
Individual wall and process CPU samples, compiler times and profiles are
under `temp/phase26/` on the measuring machine. Reproduce the current
comparison with `make benchmark-json-release` and the commands in the
[development guide](../docs/development.md#json-release-benchmark).

The six longer count pairs ranged from 5.28× to 5.33× Rust.
The six longer checksum pairs ranged from 4.79× to 5.11× Rust.

Current Crystal took about 15% less wall time than the table scanner on
both consumers. Entry-run specialization produced the largest individual
gain. The dispatch change was small on this input. The generated source
grew by 2,867 bytes (1.4%) and executable text by 2,184 bytes (0.13%).
Median clean consumer build time was 38.7 s with the current backend and
38.9 s with the table backend. The difference is smaller than the observed
build variation. This fixture supplies no evidence for imposing a size
cutoff.

Two-second macOS samples of the 500,000-round Crystal consumers put the
generated matcher at the top of the stack in 539 of 703 main-thread count
samples (77%) and 507 of 709 checksum samples (72%). Replaying the
generated transition tables over the file found 2,655 general scanner
iterations. Quoted tokens accounted for 2,624, including 2,326 transitions
from one interior state to itself. The existing entry fast paths cannot
reach this state directly. Rust's `generator/fast_loop.rs` emits loops for
self-edges inside tokens and resumes at the first byte outside the loop.
This gives Phase 27 a specific generator change to measure.

The Phase 22 hand-written scalar matcher was rebuilt with the current
public dispatch. Eight alternating pairs on the original grammar gave
these median wall-time ratios. Count and checksum use the same consumers
as the generated scanner.

| Original input | Hand-written/generated count | Hand-written/generated checksum | Phase 25 generated/Rust count | Phase 25 generated/Rust checksum |
| --- | ---: | ---: | ---: | ---: |
| Default | 1.13× | 1.13× | 4.26× | 2.80× |
| Long identifiers | 1.90× | 1.81× | 1.81× | 1.80× |
| Mixed identifiers | 1.62× | 1.48× | 2.27× | 2.22× |

The generated scanner was faster than this hand-written control in all
eight pairs on each workload and consumer. Only the long-identifier
workload met the 2× target in the Phase 25 Rust comparison. JSON adds a
different measured bottleneck. All experiments used the locked regex shards.

## Phase 27. Byte loops inside nonaccepting states

Baseline `f0f008c`, Crystal 1.22.3, arm64 macOS, vendored Logos v0.16.1
(`c7d40fa`). Rust emits a membership loop at graph states with a self-edge
in `logos-codegen/src/generator/fast_loop.rs`. The resolved Crystal scanner
now reuses its four-byte membership loop inside a live, non-start state
when a self-transition cannot update the previously saved winner. It stops
on the first nonmember or at EOF. The table scanner processes that exit.
There is one eligible state in the JSON grammar. The original grammar has
none, so its generated source remains byte-identical (13,195 bytes).

The red generation check required an interior call to the byte scanner.
Differential specs compared all byte exits at eight run lengths, including
incomplete escapes, UTF-8, earlier winners and EOF. Both release contracts
passed. JSON generated source grew from 205,918 to 207,551 bytes. Its
Mach-O text grew by 660 bytes, from 1,744,440 to 1,745,100.

Release binaries ran serially, with two warmups each and all six orders
of baseline, candidate and Rust. JSON scanned 135 tokens per round and
the original workloads emitted 5,000. Times are candidate mean ± sample SD
in seconds. Ratios are medians of within-round comparisons. Raw timings
are under `temp/phase27/` on the measuring machine. Use
`make benchmark-json-release benchmark-release` to produce the binaries
and `benchmarks/compare_pairs.py` for paired comparisons.

| Workload | Consumer | Rounds | Wall s | Wall vs baseline | CPU vs baseline | Wall vs Rust | CPU vs Rust |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| json | count | 60,000 | 0.218 ± 0.001 | 0.375× | 0.412× | 1.954× | 2.547× |
| json | checksum | 60,000 | 0.236 ± 0.006 | 0.396× | 0.473× | 1.882× | 2.672× |
| json-confirm | count | 180,000 | 0.664 ± 0.024 | 0.382× | 0.443× | 2.038× | 2.798× |
| json-confirm | checksum | 180,000 | 0.684 ± 0.010 | 0.391× | 0.422× | 1.900× | 2.409× |
| short | count | 6,000 | 0.326 ± 0.004 | 1.001× | 1.002× | 4.202× | 4.282× |
| short | checksum | 6,000 | 0.377 ± 0.018 | 0.992× | 0.993× | 2.992× | 3.031× |
| long | count | 500 | 0.054 ± 0.001 | 0.997× | 0.997× | 1.792× | 1.853× |
| long | checksum | 500 | 0.059 ± 0.001 | 0.994× | 0.993× | 1.781× | 1.827× |
| mixed | count | 1,000 | 0.083 ± 0.001 | 0.996× | 0.996× | 2.234× | 2.296× |
| mixed | checksum | 1,000 | 0.096 ± 0.003 | 1.002× | 1.001× | 2.213× | 2.264× |

**Decision.** Keep the interior byte loop. It materially reduces public JSON
time in both series. The longer JSON count comparison still exceeds the
2× wall-time target. The original grammar has identical generated code and
executable text size (1,627,596 bytes). Its timings provide a noise control.

## Phase 28. Keyword and identifier forks

Baseline `ff8d6ec`, Crystal 1.22.3 on arm64 macOS, vendored Logos
v0.16.1 (`c7d40fa`). Rust's `generator/fork.rs` emits comparisons or
a lookup table for graph edges. Crystal reuses the proven identifier run.
For every proper prefix, the generator checks that every other byte takes
the ordinary transition and that EOF selects the ordinary token. At the
keyword end, exiting bytes and EOF must select the keyword, and every
continuation must resume the ordinary run. This permits one scan to the
token boundary, followed by a spelling comparison only at keyword length.
The prototype qualifies two- through eight-byte string literals whose
bytes have singleton DFA classes. Competing prefixes that fail this proof
use the general scanner.

The first candidate compared the literal and its delimiter before falling
back to the table. The second design also specializes the ordinary identifier
outcome. Its focused characterization went red on the literal-first version,
then passed for all 256 exit bytes, nonzero starts, EOF, competing literals,
explicit priority and longer identifiers.
The release contract compares `l le let let9 let_ lett LET leté` with Rust.

All timing series used two warmups per binary and all six execution orders
of baseline, candidate and vendored Rust. Each row gives mean candidate
wall seconds ± sample SD and median paired ratios. Original fixture rounds
emit 5,000 tokens, shipped JSON emits 135, and the two additional checksum
controls emit 7,000. Raw samples are under `temp/phase28/powered/` on the
measuring machine. Both toolchains used the existing release build targets.

| Fixture | Consumer | Rounds | Wall s | Wall vs previous | CPU vs previous | Wall vs Rust |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| short | count | 6,000 | 0.893 ± 0.321 | 0.889× | 0.893× | 3.745× |
| short | checksum | 6,000 | 1.046 ± 0.104 | 1.097× | 1.092× | 3.298× |
| short-confirm | count | 36,000 | 4.895 ± 0.127 | 0.874× | 0.874× | 3.692× |
| short-confirm | checksum | 36,000 | 6.151 ± 0.448 | 1.047× | 1.024× | 3.250× |
| long | count | 500 | 0.144 ± 0.004 | 0.936× | 0.952× | 1.700× |
| long | checksum | 500 | 0.166 ± 0.009 | 0.976× | 0.965× | 1.714× |
| mixed | count | 1,000 | 0.225 ± 0.009 | 0.949× | 0.942× | 2.149× |
| mixed | checksum | 1,000 | 0.255 ± 0.007 | 0.967× | 0.956× | 2.104× |
| json | count | 60,000 | 0.527 ± 0.206 | 0.989× | 0.955× | 2.371× |
| json | checksum | 60,000 | 0.712 ± 0.017 | 1.001× | 0.994× | 2.087× |
| keywords | checksum | 2,000 | 0.535 ± 0.021 | 0.818× | 0.817× | 3.436× |
| prefixes | checksum | 2,000 | 0.522 ± 0.008 | 0.768× | 0.779× | 3.081× |

The power-checked literal-first control took 1.019× baseline time on
prefix-heavy identifiers and 0.716× on exact keywords. The run-first
candidate improved both. The controls repeat `l le lets letters _l let9
let_` or seven copies of `let` on each of 1,000 lines using the public
checksum consumer. The original matcher grew by 340 generated bytes and
316 Mach-O text bytes. Both the JSON matcher source and its text size were
identical to Phase 27.

The short checksum varied across the six-order comparisons. A further
16 alternating baseline/candidate pairs at 18,000 rounds gave a median
wall ratio of 0.997× and CPU ratio of 0.993×, with eight wins each.
Mean wall times were 2.999 ± 0.281 s and 2.946 ± 0.230 s respectively.
Short-token count improved in both series. The data do not establish a
short-fixture checksum speedup.

**Power conditions.** Discarded the interrupted battery run. The reported
timings use fresh AC-powered comparisons with the guard from `a092f53`.
The Mac was charging with Low Power Mode off, nominal thermal state and
no reported CPU limit at every sample boundary. Background load still
affected dispersion. The JSON timings demonstrate the variation even with
byte-identical generated code.

**Decision.** Keep the run-first specialization. On the longer short-token
count series it reduced elapsed time by 12.6%. It also reduced prefix-heavy
checksum time by 23.2% and exact-keyword checksum time by 18.2%. The default
fixture still exceeded twice the Rust wall time.

## Phase 29. Restart after plain skips inside the iterator loop

Baseline `06640ec`, Crystal 1.22.3 on arm64 macOS, vendored Logos v0.16.1
(`c7d40fa`). Rust's `logos-codegen/src/generator/leaf.rs` calls `trivia`
and restarts its root state after a skip. Crystal already has this loop in
`Lexer#next`, where it sets the next span start and clears callback data.
Arm64 disassembly showed an out-of-line call to `BenchmarkToken.lex` on
every iteration for both benchmark consumers. The two-second default count
profile put 580 of 1,298 main-thread samples in that lex method, 415 in the
registered matcher and 231 in checked cursor movement. These are exclusive
top-of-stack samples. They include work inside each method.

In a baseline control, 5,000 semicolons took 0.083 s mean per sample to
checksum. Adding a single skipped space after each took 0.133 s for the
same token count and 2,400 scans. Scanning and cursor movement also contribute
to the difference. The original short workload has 4,000 whitespace skips
per 5,000 emitted tokens.

The DSL now asks Crystal to inline the lex method when the grammar contains
a callback-free skip. That puts the plain-action branch and iterator restart
in the same compiled function. It reuses the existing handling of span
starts, payloads, EOF and matcher replacement. Direct `Token.lex` still
executes one match. Release disassembly went from two direct call sites for
`BenchmarkToken.lex` to zero. The indirect call to the registered matcher
still allows late replacement.

A binary-source spec covers a direct skip followed by successive skips,
a matcher that replaces itself during a skip, an invalid byte, and a final
skip. It asserts exact match offsets, token and error spans and the EOF span.
The text callback stream and its saved payloads passed. Baseline and candidate
debug output for leading whitespace, a plain token, an error and a final
skip matched exactly. Both Rust release contracts passed.

Each row gives baseline and candidate mean wall seconds ± sample SD and
median candidate/baseline ratios. Runs alternated order after one warmup
in each order. Short, long and mixed inputs matched 5,000 tokens per scan.
Shipped JSON matched 135. The callback control consumed the numeric
payloads on the same 3,000-token fixture in both builds.

| Workload | Rounds | Baseline wall s | Candidate wall s | Paired wall | Paired CPU | Wall wins |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| dense | 2,400 | 0.086 ± 0.008 | 0.079 ± 0.001 | 0.916× | 0.913× | 7/8 |
| spaced | 2,400 | 0.138 ± 0.008 | 0.113 ± 0.001 | 0.824× | 0.822× | 8/8 |
| short-count | 6,000 | 0.294 ± 0.004 | 0.253 ± 0.002 | 0.861× | 0.863× | 8/8 |
| short-checksum | 6,000 | 0.397 ± 0.025 | 0.276 ± 0.003 | 0.696× | 0.697× | 8/8 |
| long-count | 500 | 0.051 ± 0.001 | 0.049 ± 0.001 | 0.952× | 0.948× | 8/8 |
| long-checksum | 500 | 0.061 ± 0.002 | 0.051 ± 0.000 | 0.838× | 0.836× | 8/8 |
| mixed-count | 1,000 | 0.080 ± 0.001 | 0.071 ± 0.001 | 0.891× | 0.891× | 8/8 |
| mixed-checksum | 1,000 | 0.099 ± 0.012 | 0.076 ± 0.001 | 0.783× | 0.783× | 8/8 |
| json-count | 60,000 | 0.239 ± 0.004 | 0.240 ± 0.008 | 1.013× | 0.983× | 2/8 |
| json-checksum | 60,000 | 0.250 ± 0.005 | 0.250 ± 0.002 | 0.996× | 0.994× | 4/8 |
| callbacks | 1,600 | 0.120 ± 0.001 | 0.119 ± 0.003 | 1.001× | 0.988× | 3/8 |

In six longer pairs at 24,000 rounds, short-token count and checksum took
0.862× and 0.683× baseline wall time (0.862× and 0.681× CPU). Spaced
punctuation at 9,600 rounds took 0.866× baseline wall time. All six pairs
favored the candidate on each control. JSON count at 180,000 rounds was
flat across ten pairs, with five wins, 1.001× wall time and 0.977× CPU.
The callback control was also flat. The public benchmark gained 376 bytes
of Mach-O text, JSON lost 104 bytes and callback text size was unchanged.

| Candidate vs vendored Rust | Rounds | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| Short | 36,000 | 3.359× | 3.376× | 2.070× | 2.076× |
| Long | 3,000 | 1.622× | 1.631× | 1.528× | 1.536× |
| Mixed | 6,000 | 1.877× | 1.889× | 1.766× | 1.776× |

These are medians of six alternating Crystal/Rust pairs after warmups.
Both long and mixed inputs were within twice Rust wall time in this series.
The short workload still exceeds the target for both consumers. The power
guard checked each sample boundary. Raw wall and process CPU samples and
the arm64 disassembly are under `temp/phase29/` on the measuring machine.
Build with `make benchmark-release benchmark-json-release` and compare the
saved binaries with `benchmarks/compare_pairs.py`.

**Decision.** Keep the conditional inline annotation. It eliminates the
out-of-line action call in the short release benchmark, and the larger
skip-heavy comparisons confirmed the public gain.

The optimized short-count profile placed 988 of 1,524 main-thread samples
in the public iterator, 479 in the matcher and 55 in the caller. Cursor
checks now inline into the iterator. Arm64 disassembly shows the caller
testing the matcher proc context, making an indirect call, then moving four
return registers and inspecting the result tags. That gives the next phase
a specific comparison to make. All recorded timing endpoints reported AC
power, 100% charge, Low Power Mode off, nominal thermal state and no
reported CPU limit.

## Phase 30. Compact matcher returns

**Decision.** Keep the Phase 29 implementation. Both prototypes passed the
release contracts, but each slowed the public iterator on short input.

Vendored Logos v0.16.1 (`c7d40fa`) emits the selected token or callback in
`logos-codegen/src/generator/leaf.rs`. Crystal calls a replaceable matcher
and then dispatches the action. We tested returning two Int32 fields (width
and pattern ID) for single-winner matchers. A negative ID encoded either an
empty miss or the width of a failed prefix. Unresolved winners continued to
use the general result. On arm64, the compact call returned in two registers
and the existing general call used four.

The first prototype provided the general API through an adapter around the
compact proc. The second registered a separate proc for each API and kept
the compact hit path separate. The first scanner improved in isolation.
Neither public iterator benefited. These timings measure the complete
implementations, including changes to dispatch and compiler code layout.

Median prototype/Phase 29 ratios follow. Each series used eight alternating
pairs after warmups in both orders. Wall wins count the second prototype's
pairs below 1.0. Both scanners ran 6,000 rounds. Short, long and mixed used
6,000, 500 and 1,000 rounds respectively (5,000 tokens per round). JSON used
60,000 rounds of 135 tokens and the callback control used 1,600 rounds of
3,000 tokens. Short confirmation runs used 24,000 rounds.

| Workload | Adapter wall | Adapter CPU | Direct wall | Direct CPU | Direct wins / pairs |
| --- | ---: | ---: | ---: | ---: | ---: |
| scanner | 0.958× | 0.957× | 1.171× | 1.173× | 0/8 |
| adapter | 1.253× | 1.254× | 1.278× | 1.281× | 0/8 |
| short-count | 1.120× | 1.119× | 1.189× | 1.187× | 0/8 |
| short-checksum | 1.150× | 1.149× | 1.157× | 1.158× | 0/8 |
| long-count | 1.025× | 1.028× | 1.075× | 1.077× | 0/8 |
| long-checksum | 1.062× | 1.058× | 1.074× | 1.079× | 0/8 |
| mixed-count | 1.097× | 1.096× | 1.139× | 1.141× | 0/8 |
| mixed-checksum | 1.081× | 1.084× | 1.076× | 1.075× | 0/8 |
| json-count | 1.043× | 1.048× | 1.050× | 1.026× | 0/8 |
| json-checksum | 1.033× | 1.006× | 1.017× | 0.996× | 1/8 |
| callbacks | 1.036× | 1.078× | 0.989× | 0.974× | 6/8 |
| confirm-short-count | 1.136× | 1.136× | 1.149× | 1.134× | 0/8 |
| confirm-short-checksum | 1.154× | 1.154× | 1.117× | 1.117× | 0/8 |

Adapter short confirmation ranges were 1.116–1.157× for counting and 1.111–1.220× for checksums.
Direct short confirmation ranges were 1.094–1.208× for counting and 1.078–1.177× for checksums.

| Size in bytes | Phase 29 | Adapter | Direct |
| --- | ---: | ---: | ---: |
| Short benchmark generated source | 13,535 | 13,492 | 13,659 |
| JSON generated source | 207,551 | 207,508 | 207,666 |
| Public benchmark executable text | 1,628,288 | 1,629,044 | 1,633,684 |
| JSON executable text | 1,744,996 | 1,745,588 | 1,753,640 |
| Callback executable text | 1,632,444 | 1,632,900 | 1,636,112 |

Fresh retained Crystal / vendored Rust ratios use six alternating pairs per consumer.

| Input | Rounds | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| Short | 36,000 | 3.415× | 3.428× | 2.282× | 2.259× |
| Long | 3,000 | 1.675× | 1.665× | 1.610× | 1.607× |
| Mixed | 6,000 | 2.009× | 2.020× | 1.765× | 1.775× |

The guard checked AC power, Low Power Mode, CPU limits and thermal state at
both ends of each sample. A thermal warning discarded the incomplete series
before retry. Raw samples, patches and disassembly are in `temp/phase30/`
on the measuring machine. The Crystal executables used Crystal 1.22.3 with
`--release`. The Rust reference used the project's locked
release benchmark. The retained specs cover truncated UTF-8 prefixes, binary
hits and misses at EOF, and a saved callback payload across matcher replacement.

## Phase 31. Checked cursor advancement

Vendored Logos v0.16.1 (`c7d40fa`) uses an unsigned public bump, then checks
`is_char_boundary` for strings or the slice length for bytes
(`src/lexer.rs` and `src/source.rs`). Crystal also accepts backward movement
within the current token and must preserve the span on failure. Its release
iterator checked the widened position against the cached slice size, then
loaded the string length and compared the index again before testing the byte.
The prototype reused the checked position. For strings it tested the cached
byte only at interior offsets. For binary input the bounds check sufficed.
Other source types retained their own boundary predicate.

As a negative control, dropping the boundary predicate produced four focused
spec failures. Restoring continuation-byte validation passed all 14 focused
examples. The new cases exercise all continuation positions in two-, three-
and four-byte scalars, zero and backward movement, signed extremes, binary
offsets and invalid replacement widths after a token. Both release contracts
also checked the output against Rust.

The baseline was `9389b56`. Built serially with Crystal 1.22.3
(`make benchmark-release benchmark-json-release`), the binaries ran in
alternating order after two warmups each. Each sample used the wall and
child CPU measurements and power checks in `benchmarks/compare_pairs.py`.
Punctuation inputs used 5,000 semicolons, dense or space-separated, for
2,400 rounds. The 5,000-token short, long and mixed fixtures ran for 6,000,
500 and 1,000 rounds. JSON used 60,000 rounds of 135 tokens and callbacks
1,600 rounds of 3,000 tokens. Confirmation used 24,000 short rounds and 9,600 punctuation rounds.

| Input / consumer | Baseline wall s ± SD | Candidate wall s ± SD | Paired wall | Paired CPU | Wall wins |
| --- | ---: | ---: | ---: | ---: | ---: |
| dense | 0.079 ± 0.003 | 0.128 ± 0.001 | 1.646× | 1.649× | 0/8 |
| spaced | 0.118 ± 0.006 | 0.107 ± 0.004 | 0.909× | 0.907× | 7/8 |
| short-count | 0.255 ± 0.004 | 0.250 ± 0.004 | 0.981× | 0.979× | 7/8 |
| short-checksum | 0.274 ± 0.007 | 0.265 ± 0.003 | 0.960× | 0.960× | 7/8 |
| long-count | 0.050 ± 0.001 | 0.050 ± 0.001 | 1.021× | 1.018× | 1/8 |
| long-checksum | 0.051 ± 0.001 | 0.049 ± 0.000 | 0.963× | 0.964× | 8/8 |
| mixed-count | 0.073 ± 0.006 | 0.072 ± 0.004 | 1.006× | 1.004× | 3/8 |
| mixed-checksum | 0.082 ± 0.009 | 0.077 ± 0.006 | 0.954× | 0.954× | 6/8 |
| json-count | 0.235 ± 0.007 | 0.237 ± 0.007 | 1.017× | 0.959× | 3/8 |
| json-checksum | 0.255 ± 0.017 | 0.254 ± 0.017 | 1.009× | 1.036× | 2/8 |
| callbacks | 0.120 ± 0.003 | 0.118 ± 0.002 | 0.978× | 0.944× | 6/8 |
| confirm-short-count | 1.022 ± 0.019 | 1.017 ± 0.037 | 0.988× | 0.988× | 4/6 |
| confirm-short-checksum | 1.143 ± 0.057 | 1.070 ± 0.013 | 0.949× | 0.949× | 6/6 |
| confirm-dense | 0.350 ± 0.136 | 0.691 ± 0.464 | 1.710× | 1.694× | 0/6 |
| confirm-spaced | 0.685 ± 0.134 | 0.656 ± 0.130 | 0.959× | 0.957× | 5/6 |

| Candidate / Rust | Rounds | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| Short | 24,000 | 3.422× | 3.380× | 2.618× | 2.305× |
| Long | 2,000 | 1.689× | 1.698× | 1.467× | 1.473× |
| Mixed | 4,000 | 1.907× | 1.921× | 1.721× | 1.733× |

**Decision.** Retain the Phase 30 implementation. In the six longer pairs,
dense punctuation took 1.710× baseline wall time (range
1.653–2.606×). Spaced punctuation took 0.959×, and the
short checksum took 0.949×. The dense regression repeated
on every run. Disassembly confirmed that the candidate removed the string
length reload and second bounds check before the interior byte load.
Wall times varied more on the shared machine in the longer runs. The dense
CPU median also rose 69.4%. All 296 recorded samples began and ended on AC
power with Low Power Mode off, nominal thermal state and no reported CPU limit.
The instruction changes alone do not explain the dense regression.

Executable text shrank by 184 bytes in the public benchmark, 296 bytes
in JSON and 72 bytes in the callback driver. The generated matcher source
was identical. The Rust ratios above describe the rejected candidate.
The [Phase 30 comparisons](#phase-30-compact-matcher-returns) describe the
retained implementation.

Raw samples, disassembly and the timing driver are under `temp/phase31/` on the measuring host.

## Phase 32. Out-of-line prebuild binding validation

Rust Logos v0.16.1 (`c7d40fa`) generates its token actions in
`logos-codegen/src/generator/leaf.rs`. Crystal also accepts matcher
registrations at runtime and verifies a new binding against the active
declaration on first use. The prototype put `@[NoInline]` on the DSL's
`validate_generated_binding` method. The identity check still runs before
the matcher at each offset. The new spec rejects a stale replacement twice
on the same lexer, checks the diagnostic and span, restores the original
binding and resumes. Incorrectly checking only the first registration
made this spec fail.

| Release code on arm64 | Baseline iterator bytes | Candidate iterator bytes | Baseline hash call sites | Candidate hash call sites |
| --- | ---: | ---: | ---: | ---: |
| BenchmarkToken | 9,544 | 7,488 | 55 | 0 |
| JSON Token | 5,180 | 1,456 | 109 | 0 |

Each iterator acquired one call site for the out-of-line validation method.
The change in whole-executable text was +36 bytes for the public benchmark,
−104 for JSON and +12 for callbacks. Code size measures layout, while the
paired runs below measure its effect on the two paths.

Built against `60016f1` with Crystal 1.22.3 and
`make benchmark-release benchmark-json-release`. The first-token probe
started its clock just before the first `next` on a fresh process's lexer
for `"let"` and verified the token and span. Each pair alternated launch
order. After two warmups, 24 pairs yielded median first-token times of 5.90 µs (baseline) and 4.08 µs (candidate).

For throughput, the table reports means and sample standard deviations in
seconds, plus medians of paired time ratios. Each binary warmed up twice.
The short, long and mixed series used 6,000, 500 and 1,000 rounds of 5,000
tokens. Dense and spaced punctuation used 2,400 rounds of 5,000 semicolons.
JSON used 60,000 rounds of 135 tokens and callbacks used 1,600 rounds of
3,000. Longer comparisons used 24,000 short, 9,600 dense and 180,000 JSON rounds.

| Input / consumer | Baseline wall s ± SD | Candidate wall s ± SD | Paired wall | Paired CPU | Wall wins |
| --- | ---: | ---: | ---: | ---: | ---: |
| dense | 0.086 ± 0.007 | 0.090 ± 0.002 | 1.064× | 1.065× | 2/8 |
| spaced | 0.117 ± 0.002 | 0.113 ± 0.002 | 0.975× | 0.974× | 8/8 |
| short-count | 0.259 ± 0.004 | 0.255 ± 0.005 | 0.984× | 0.983× | 7/8 |
| short-checksum | 0.321 ± 0.051 | 0.312 ± 0.018 | 1.042× | 1.044× | 3/8 |
| long-count | 0.063 ± 0.005 | 0.062 ± 0.004 | 1.020× | 0.994× | 3/8 |
| long-checksum | 0.066 ± 0.003 | 0.063 ± 0.002 | 0.982× | 0.994× | 5/8 |
| mixed-count | 0.110 ± 0.032 | 0.106 ± 0.029 | 0.983× | 0.943× | 6/8 |
| mixed-checksum | 0.082 ± 0.003 | 0.081 ± 0.002 | 0.987× | 0.987× | 6/8 |
| json-count | 0.239 ± 0.003 | 0.236 ± 0.002 | 0.987× | 0.989× | 8/8 |
| json-checksum | 0.251 ± 0.002 | 0.246 ± 0.003 | 0.972× | 0.980× | 7/8 |
| callbacks | 0.122 ± 0.001 | 0.121 ± 0.001 | 0.989× | 0.990× | 6/8 |
| confirm-short-count | 1.068 ± 0.026 | 1.043 ± 0.024 | 0.985× | 0.984× | 5/6 |
| confirm-short-checksum | 1.157 ± 0.015 | 1.218 ± 0.034 | 1.050× | 1.048× | 0/6 |
| confirm-dense | 0.531 ± 0.079 | 0.564 ± 0.061 | 1.063× | 1.064× | 2/8 |
| confirm-json-count | 1.579 ± 0.118 | 1.600 ± 0.142 | 1.005× | 0.986× | 3/6 |
| confirm-json-checksum | 1.823 ± 0.138 | 1.728 ± 0.200 | 0.938× | 0.915× | 4/6 |

| Candidate / vendored Rust | Rounds | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| Short | 24,000 | 3.635× | 3.637× | 2.664× | 2.530× |
| Long | 2,000 | 1.652× | 1.651× | 1.520× | 1.519× |
| Mixed | 4,000 | 2.052× | 2.047× | 1.747× | 1.762× |

**Decision.** Retain the existing production implementation. In all six
longer pairs the public short checksum regressed, with median wall and CPU
increases of 5.0% and 4.8%. Short count improved by 1.5%. The smaller
iterator and lower median first-token latency did not translate to a
consistent gain across both consumers.

All recorded samples began and ended on AC power with nominal thermal state, Low Power Mode off and no reported CPU limit. The timing drivers, release probes and raw samples are in `temp/phase32/` on the measuring host.

## Phase 33. Packed byte membership tables

Rust Logos v0.16.1 (`c7d40fa`) interns equal byte sets in
`Generator::add_test_to_lut`. Each byte can belong to up to eight sets
in a table. `render_luts` starts another 256-byte table for the ninth
distinct set. The Crystal prototype used the same layout for entry runs,
keyword forks and interior runs, leaving the four-byte scanner loop intact.

The short benchmark's membership table fell from 768 to 256 bytes and JSON's
from 512 to 256. Generated source sizes fell from 13,535 to 10,542 bytes and
from 207,551 to 206,084 bytes respectively. Arm64 public executable text
shrank by 104 bytes (JSON by 80 and scanner-only by 100). In the registered
benchmark matcher the compiler replaced 20 zero-test branch sites with
bit-test branches. Both versions contained 46 byte-load instructions.

The nine-set fixture adds a repeated set and a shared member, then verifies
winners and widths against the checked scanner and explicit expectations.
Every possible exit byte is checked at a nonzero starting offset near the
four-byte loop boundaries. An interior run checks failed prefixes and EOF.
The initial size assertion failed with 2,560 bytes and passed with 512.

Baseline `13b95f7`, Crystal 1.22.3 on arm64. Build with
`make benchmark-release benchmark-json-release`. After two warmups per
binary, alternate order in each pair. The table gives mean wall seconds
and sample standard deviations, plus median paired time ratios. The
5,000-token short, long and mixed workloads used 6,000, 500 and 1,000
rounds. Punctuation used 2,400 rounds. JSON used 60,000 rounds of 135
tokens and callbacks used 1,600 rounds of 3,000 tokens. Confirmation used
24,000 short, 2,000 long, 4,000 mixed, 9,600 dense and 180,000 JSON rounds.

| Input / consumer | Baseline wall s ± SD | Candidate wall s ± SD | Paired wall | Paired CPU | Wall wins |
| --- | ---: | ---: | ---: | ---: | ---: |
| dense | 0.096 ± 0.006 | 0.106 ± 0.004 | 1.115× | 1.117× | 0/8 |
| spaced | 0.117 ± 0.004 | 0.114 ± 0.005 | 0.970× | 0.972× | 6/8 |
| scanner-short | 0.145 ± 0.006 | 0.145 ± 0.007 | 1.000× | 1.000× | 4/8 |
| short-count | 0.291 ± 0.016 | 0.300 ± 0.034 | 0.992× | 0.994× | 5/8 |
| short-checksum | 0.296 ± 0.013 | 0.293 ± 0.009 | 0.982× | 0.994× | 5/8 |
| scanner-long | 0.039 ± 0.001 | 0.040 ± 0.002 | 1.007× | 1.014× | 4/8 |
| long-count | 0.057 ± 0.003 | 0.058 ± 0.003 | 1.007× | 1.014× | 3/8 |
| long-checksum | 0.069 ± 0.012 | 0.083 ± 0.036 | 1.035× | 1.031× | 4/8 |
| scanner-mixed | 0.050 ± 0.002 | 0.050 ± 0.002 | 0.992× | 0.995× | 5/8 |
| mixed-count | 0.075 ± 0.004 | 0.074 ± 0.004 | 0.976× | 0.977× | 6/8 |
| mixed-checksum | 0.085 ± 0.003 | 0.085 ± 0.002 | 1.005× | 1.005× | 4/8 |
| json-count | 0.255 ± 0.006 | 0.254 ± 0.005 | 1.001× | 1.033× | 4/8 |
| json-checksum | 0.244 ± 0.007 | 0.246 ± 0.005 | 1.009× | 1.035× | 4/8 |
| callbacks | 0.120 ± 0.003 | 0.123 ± 0.005 | 1.025× | 1.053× | 0/8 |
| confirm-short-count | 1.087 ± 0.037 | 1.138 ± 0.032 | 1.060× | 1.044× | 2/6 |
| confirm-short-checksum | 1.197 ± 0.028 | 1.189 ± 0.067 | 0.990× | 0.994× | 3/6 |
| confirm-long-count | 0.192 ± 0.007 | 0.193 ± 0.004 | 1.002× | 1.002× | 3/6 |
| confirm-long-checksum | 0.202 ± 0.005 | 0.203 ± 0.007 | 1.013× | 1.010× | 2/6 |
| confirm-mixed-count | 0.341 ± 0.051 | 0.305 ± 0.024 | 0.867× | 0.925× | 4/6 |
| confirm-mixed-checksum | 0.325 ± 0.019 | 0.323 ± 0.016 | 0.980× | 0.987× | 4/6 |
| confirm-dense | 0.543 ± 0.463 | 0.370 ± 0.012 | 1.237× | 1.236× | 2/8 |
| confirm-json-count | 0.669 ± 0.017 | 0.668 ± 0.012 | 0.994× | 1.009× | 5/6 |
| confirm-json-checksum | 0.722 ± 0.007 | 0.724 ± 0.009 | 0.999× | 1.014× | 3/6 |

| Packed candidate / Rust | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: |
| Short | 3.474× | 3.476× | 2.597× | 2.537× |
| Long | 1.766× | 1.741× | 1.604× | 1.617× |
| Mixed | 1.949× | 1.968× | 1.773× | 1.784× |

**Decision.** Retain the existing byte rows. In the longer comparisons the
packed scanner's public short checksum took 0.990× baseline time and the
long checksum took 1.013×. Dense punctuation took 1.237×, with
6 of 8 pairs favoring baseline. The smaller tables produced no
repeatable overall gain on the public short-token workload. Dense wall
ratios ranged from 0.256× to 1.368× on the shared machine. All eight
dense CPU pairs favored baseline (median 1.236×). The measurements
establish the effect of these binaries without isolating its cause.

All recorded samples began and ended on AC power, with nominal thermal state, Low Power Mode off and no reported CPU limit. Raw pairs, release binaries and disassembly are under `temp/phase33/` on the measuring host.

## Phase 34. Eight-byte run loops

Vendored Logos v0.16.1 (`c7d40fa`) calls `fast_loop_macro(8)` in
`logos-codegen/src/generator/mod.rs`. Its fast loop in
`generator/fast_loop.rs` checks one block's bounds, tests the bytes in
order, then handles the tail one byte at a time. The Crystal prototype
changed the unroll factor from four to eight, using the Phase 33 byte rows
and the existing scalar tail. Omitting the eighth lane made the new padded
exit test fail. Checking that lane restored the exact token width. The
expanded tests cover two blocks, binary exits, EOF, nonzero offsets and
an unfinished interior run with a previously accepted token.

Each full iteration has one block-end bounds comparison and four or eight
conditional membership tests, respectively. A scalar tail uses one end
comparison and one membership test per byte. In the arm64 eight-byte
matcher, LLVM emitted four direct calls to one shared run function. The
four-byte matcher had no such calls. The wider source block therefore
changed code placement too. The timing differences include both effects.
Whole-executable text fell by 240 bytes for the public benchmark and its
scanner-only driver, and by 288 bytes for JSON. Generated source grew by
364 bytes in each grammar.

The baseline was `0d54e3d`, built with Crystal 1.22.3 in release mode.
Run `make benchmark-release benchmark-json-release` to generate and verify
the public binaries. Timing used two warmups per binary and alternating
order, with four pairs for the width sweep and six for the other groups.
Each pair had to pass the AC power, Low Power Mode, thermal and CPU-limit
checks at both ends of each sample. The table gives mean wall seconds
and sample SD, plus median candidate/baseline wall and process CPU ratios.

Short, long and mixed used 6,000, 500 and 1,000 rounds of 5,000 tokens.
The longer confirmation runs and Rust measurements used four times those
round counts. The identifier width sweep used 4,000 rounds (8 bytes is the
short fixture above). Dense and spaced punctuation used 4,800 rounds, JSON
used 120,000 rounds of 135 tokens, and callbacks used 3,200 rounds of 3,000.

| Input / consumer | Baseline wall s ± SD | Candidate wall s ± SD | Paired wall | Paired CPU | Wall wins |
| --- | ---: | ---: | ---: | ---: | ---: |
| scan-short | 0.292 ± 0.042 | 0.330 ± 0.049 | 1.123× | 1.154× | 1/6 |
| short-count | 0.595 ± 0.060 | 0.677 ± 0.078 | 1.129× | 1.120× | 0/6 |
| short-sum | 0.425 ± 0.044 | 0.485 ± 0.027 | 1.125× | 1.125× | 0/6 |
| confirm-short-count | 1.310 ± 0.052 | 1.462 ± 0.041 | 1.111× | 1.111× | 0/6 |
| confirm-short-sum | 1.767 ± 0.345 | 2.053 ± 0.148 | 1.197× | 1.198× | 1/6 |
| scan-long | 0.052 ± 0.010 | 0.055 ± 0.009 | 1.024× | 1.024× | 0/6 |
| long-count | 0.067 ± 0.002 | 0.068 ± 0.002 | 1.012× | 1.009× | 0/6 |
| long-sum | 0.073 ± 0.004 | 0.072 ± 0.003 | 0.984× | 0.986× | 4/6 |
| confirm-long-count | 0.303 ± 0.026 | 0.325 ± 0.019 | 1.042× | 1.042× | 0/6 |
| confirm-long-sum | 0.323 ± 0.068 | 0.380 ± 0.113 | 1.083× | 1.065× | 1/6 |
| scan-mixed | 0.084 ± 0.005 | 0.086 ± 0.007 | 1.016× | 1.013× | 2/6 |
| mixed-count | 0.111 ± 0.008 | 0.115 ± 0.006 | 1.068× | 1.072× | 1/6 |
| mixed-sum | 0.228 ± 0.017 | 0.258 ± 0.028 | 1.136× | 1.053× | 0/6 |
| confirm-mixed-count | 0.868 ± 0.296 | 1.015 ± 0.275 | 1.179× | 1.082× | 1/6 |
| confirm-mixed-sum | 0.853 ± 0.110 | 1.002 ± 0.119 | 1.179× | 1.138× | 0/6 |
| scan-7 | 0.177 ± 0.022 | 0.177 ± 0.009 | 0.988× | 1.018× | 2/4 |
| public-7 | 0.388 ± 0.065 | 0.383 ± 0.026 | 1.016× | 1.015× | 1/4 |
| scan-9 | 0.203 ± 0.007 | 0.229 ± 0.020 | 1.117× | 1.107× | 0/4 |
| public-9 | 0.488 ± 0.104 | 0.486 ± 0.079 | 1.018× | 1.039× | 2/4 |
| scan-15 | 0.222 ± 0.074 | 0.230 ± 0.083 | 1.054× | 1.071× | 1/4 |
| public-15 | 0.550 ± 0.010 | 0.601 ± 0.016 | 1.086× | 1.068× | 0/4 |
| scan-16 | 0.274 ± 0.006 | 0.277 ± 0.005 | 1.008× | 1.013× | 0/4 |
| public-16 | 0.487 ± 0.040 | 0.507 ± 0.065 | 1.060× | 1.044× | 1/4 |
| scan-17 | 0.198 ± 0.012 | 0.187 ± 0.012 | 0.951× | 0.952× | 3/4 |
| public-17 | 0.403 ± 0.023 | 0.400 ± 0.019 | 0.989× | 0.999× | 3/4 |
| dense | 0.274 ± 0.025 | 0.305 ± 0.027 | 1.129× | 1.146× | 1/6 |
| spaced | 0.540 ± 0.139 | 0.534 ± 0.147 | 0.954× | 0.980× | 4/6 |
| json-count | 1.105 ± 0.182 | 1.137 ± 0.172 | 1.040× | 1.042× | 2/6 |
| json-sum | 0.963 ± 0.095 | 0.963 ± 0.089 | 1.015× | 1.034× | 2/6 |
| callbacks | 0.580 ± 0.068 | 0.622 ± 0.061 | 1.065× | 1.054× | 1/6 |

| Eight-byte candidate / Rust | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: |
| Short | 3.717× | 3.720× | 2.714× | 2.687× |
| Long | 1.674× | 1.684× | 1.522× | 1.531× |
| Mixed | 2.109× | 1.958× | 1.974× | 1.961× |

**Decision.** Keep the four-byte loop. In six longer short-token pairs,
the eight-byte version took 11.1% more wall time for counts and 19.7%
more for checksums. Paired CPU medians increased by 11.1% and 19.8%.
All six count pairs favored four bytes. Longer 256-byte identifier and
mixed-input medians also favored four bytes on both consumers. The busy
host produced wide wall-time ranges, especially on mixed input. The next
experiment separates the observed function-call difference from block width.

Raw samples and the measurement driver are under `temp/phase34/` on the measuring host.

## Phase 35. Inlining the eight-byte run loop

**Qualification correction from Phase 36.** The former power guard could
accept `pmset` permission errors with exit status zero. Sandboxed queries
can also report a different Foundation thermal state from host queries.
The saved Phase 35 snapshots omit raw query output and cannot exclude this
failure. Its timing table is historical evidence with unverified thermal
qualification; repeat it with the corrected guard and host access before
using it as a qualified performance comparison. The disassembly and
correctness contracts remain valid. The production four-byte emitter was
retained, so no eight-byte optimization shipped from these timings.

**Complete, candidates rejected.** Retain the shipped four-byte loop.
Baseline A is the production emitter at `96c1022` (unchanged at the session
HEAD `d938a04`). B changes only the block width to eight, and C adds
`@[AlwaysInline]` to B's generated `scan_run`. The vendored Rust
`fast_loop_macro(8)` expands at each selected state. All three builds pass
21 prebuilt specs, the benchmark's Rust token/span/count/checksum contract,
the JSON Rust token/payload contract, and the callback contract.

Crystal 1.22.3, LLVM 23.1.6, arm64 macOS; `--release`, two Crystal build
workers, locked offline Cargo dependencies, regex-automata 0.2.1 and
regex-syntax 0.5.0 at `1623e24`, without shard edits. The final gates use a workspace cache under `temp/`;
the default user cache denied a compiler write before any specs ran.
Build serially using
the [Phase 35 recipe](generated_lexer_performance.md#phase-35-isolate-the-cost-of-calling-the-generated-run-loop).
Save every binary before generating the next variant. Disassembly confirms
that the directive changes code placement:

| Build | Scanner run calls | Scanner matcher bytes | JSON run calls | JSON matcher bytes | Public executable text | Scanner executable text | JSON executable text |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | 0 | 1560 | 0 | 1424 | 1628288 | 318544 | 1744996 |
| B | 4 | 864 | 2 | 680 | 1628048 | 318304 | 1744708 |
| C | 0 | 2136 | 0 | 1680 | 1628864 | 319120 | 1745252 |

Matcher bytes count the generated closure's instructions, excluding B's
shared helper. Whole-executable text includes that helper. A's generated
benchmark/JSON sources contain 13,535/207,551 bytes; B adds 364 bytes to
each, and C adds another 18. Forced inlining removes the calls and expands
the matcher; its timing effect includes the resulting code layout.

Measurement command on this host: `python3 temp/phase35/timing.py`.
The driver uses `benchmarks/compare_pairs.py::measure`, two warmups per
binary, then all six permutations of A/B/C, with one round per permutation.
Each sample checks its output against the one-round Rust result multiplied
by rounds (wrapping UInt64 checksums), and verifies AC power, nominal
thermal state, Low Power Mode off and no reported CPU limit at both ends.
The callback oracle is A's contract-checked callback binary. No build or
quality gate ran during timings. Raw samples, scripts, disassembly and
saved binaries remain in `temp/phase35/` on the measuring host.

Short inputs use 6,000 rounds of 5,000 tokens; confirmation uses 24,000.
Long identifiers use 256 bytes and 2,000 public or 500 scanner rounds.
Mixed inputs use 4,000 public or 1,000 scanner rounds. Width sweeps use
4,000 rounds. Dense/spaced punctuation use 4,800 rounds of 5,000 tokens.
JSON uses 120,000 rounds of 135 tokens; callbacks use 3,200 rounds of
3,000 emitted tokens. `sum` consumes identities and spans; callbacks consume
payloads. Table entries show warm mean wall seconds ± sample SD and median
within-round ratios. The warmups are excluded; cold-start latency was not
measured. The three ratio columns have independent medians and need not
multiply exactly. Host load caused outliers, especially in short checksums
and JSON counts; those samples remain in the report.

| Workload | A wall s ± SD | B wall s ± SD | C wall s ± SD | B/A wall | C/B wall | C/A wall | C/A CPU | C/A wins |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| callbacks | 0.285 ± 0.044 | 0.286 ± 0.028 | 0.293 ± 0.044 | 1.006× | 0.999× | 1.013× | 1.021× | 1/6 |
| confirm-short-count | 1.048 ± 0.041 | 1.178 ± 0.050 | 1.077 ± 0.056 | 1.120× | 0.899× | 1.027× | 1.026× | 3/6 |
| confirm-short-sum | 1.310 ± 0.332 | 1.479 ± 0.271 | 1.210 ± 0.061 | 1.131× | 0.862× | 1.020× | 1.015× | 2/6 |
| dense | 0.186 ± 0.033 | 0.192 ± 0.023 | 0.193 ± 0.035 | 1.046× | 0.922× | 0.996× | 0.997× | 3/6 |
| json-count | 0.601 ± 0.138 | 0.562 ± 0.067 | 0.576 ± 0.072 | 1.031× | 1.071× | 0.971× | 0.982× | 3/6 |
| json-sum | 0.490 ± 0.037 | 0.563 ± 0.082 | 0.524 ± 0.079 | 1.082× | 0.947× | 1.048× | 1.068× | 2/6 |
| long-count | 0.199 ± 0.020 | 0.208 ± 0.012 | 0.195 ± 0.015 | 1.060× | 0.936× | 0.983× | 0.984× | 4/6 |
| long-sum | 0.197 ± 0.007 | 0.201 ± 0.007 | 0.189 ± 0.006 | 1.012× | 0.937× | 0.966× | 0.962× | 5/6 |
| mixed-count | 0.302 ± 0.047 | 0.322 ± 0.022 | 0.294 ± 0.039 | 1.087× | 0.891× | 0.969× | 0.969× | 4/6 |
| mixed-sum | 0.309 ± 0.021 | 0.347 ± 0.043 | 0.286 ± 0.007 | 1.124× | 0.844× | 0.941× | 0.942× | 6/6 |
| public-15 | 0.279 ± 0.060 | 0.276 ± 0.061 | 0.262 ± 0.052 | 0.983× | 1.001× | 0.977× | 1.002× | 5/6 |
| public-16 | 0.214 ± 0.015 | 0.222 ± 0.014 | 0.218 ± 0.007 | 1.041× | 1.003× | 1.022× | 1.023× | 3/6 |
| public-17 | 0.227 ± 0.015 | 0.219 ± 0.008 | 0.232 ± 0.008 | 0.977× | 1.060× | 1.010× | 1.008× | 2/6 |
| public-7 | 0.225 ± 0.006 | 0.247 ± 0.011 | 0.226 ± 0.009 | 1.084× | 0.919× | 1.006× | 1.007× | 3/6 |
| public-9 | 0.211 ± 0.024 | 0.235 ± 0.032 | 0.200 ± 0.018 | 1.128× | 0.852× | 0.973× | 0.979× | 5/6 |
| scan-15 | 0.158 ± 0.025 | 0.170 ± 0.039 | 0.171 ± 0.030 | 1.033× | 0.994× | 1.040× | 1.035× | 1/6 |
| scan-16 | 0.135 ± 0.033 | 0.125 ± 0.021 | 0.158 ± 0.029 | 0.956× | 1.296× | 1.188× | 1.191× | 1/6 |
| scan-17 | 0.113 ± 0.009 | 0.110 ± 0.012 | 0.115 ± 0.011 | 0.955× | 1.050× | 1.017× | 1.013× | 1/6 |
| scan-7 | 0.100 ± 0.007 | 0.108 ± 0.009 | 0.101 ± 0.006 | 1.072× | 0.955× | 0.997× | 0.999× | 3/6 |
| scan-9 | 0.110 ± 0.019 | 0.114 ± 0.007 | 0.102 ± 0.012 | 1.059× | 0.850× | 0.991× | 0.991× | 4/6 |
| scan-long | 0.039 ± 0.005 | 0.039 ± 0.003 | 0.041 ± 0.005 | 1.031× | 0.986× | 1.000× | 0.999× | 3/6 |
| scan-mixed | 0.052 ± 0.005 | 0.052 ± 0.003 | 0.052 ± 0.004 | 0.997× | 0.985× | 1.006× | 1.005× | 3/6 |
| scan-short | 0.143 ± 0.010 | 0.162 ± 0.015 | 0.139 ± 0.009 | 1.131× | 0.849× | 0.981× | 0.981× | 4/6 |
| short-count | 0.352 ± 0.118 | 0.391 ± 0.126 | 0.316 ± 0.054 | 1.139× | 0.847× | 0.970× | 0.971× | 4/6 |
| short-sum | 0.299 ± 0.022 | 0.330 ± 0.025 | 0.292 ± 0.014 | 1.127× | 0.916× | 0.969× | 0.969× | 4/6 |
| spaced | 0.261 ± 0.041 | 0.256 ± 0.039 | 0.262 ± 0.039 | 0.972× | 1.035× | 0.987× | 0.988× | 4/6 |

The retained A binary was compared separately with the pinned Rust binary,
using `python3 benchmarks/compare_pairs.py` with six alternating pairs,
two warmups, `--rounds 24000` for short, `2000` for long and `4000` for
mixed, with and without `--checksum`:

| Retained A / Rust | Count wall | Count CPU | Checksum wall | Checksum CPU |
| --- | ---: | ---: | ---: | ---: |
| Short | 3.678× | 3.638× | 2.587× | 2.534× |
| Long | 1.604× | 1.618× | 1.398× | 1.420× |
| Mixed | 1.983× | 2.010× | 1.656× | 1.649× |

**Decision.** Forced inlining improves the eight-byte short-count and
checksum confirmation medians relative to B by 10.1% and 13.8%. Against
shipped A, C takes 2.7% and 2.0% longer, winning only 3/6 and 2/6 rounds.
The initial 6,000-round gains therefore do not repeat at 24,000 rounds.
Mixed checksums improve by 5.9%, but JSON checksums take 4.8% longer
(CPU 6.8% longer). These results do not qualify C for adoption. They show
that the inlining choice accounts for much of B's observed slowdown in
this fixture, without establishing a universal per-call cost or a width-only
advantage. Keep A and reprofile the retained public short-token path before
selecting the next implementation change.

## Phase 36a. Reject inaccessible macOS thermal queries

**Complete.** `benchmarks/benchmark_power.py` now rejects explicit `Error:`
lines in the output of `pmset -g therm`, even when its process exits zero.
It still accepts successful queries reporting that no warning or CPU power
status has been recorded. No lexer implementation or parity disposition
changes in this checkpoint.

The live reproduction returned these sandboxed diagnostics:

```text
Error:Failed to get thermal warning level with error code 0xe00002bc
Error: Failed to get performance warning level with error code 0xe00002bc
Error: No CPU power status with error code 0xe00002bc
```

The old guard converted this into an empty CPU-limit dictionary and accepted
Foundation's sandbox thermal state of zero. A host-level check immediately
afterward returned thermal state one and successful `pmset` query output.
The current host check correctly prevents profiling while that state lasts.
A denied profiler attach also requires host process access; neither failure
is evidence of nominal measurement conditions.

The regression test failed on all four permission-error fixtures before
the fix, including mixed successful/error output. All seven Python guard
tests pass afterward, including post-sample power loss. Reproduce with
`PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s benchmarks -p test_benchmark_power.py`.
The live sandbox check now fails explicitly instead of claiming nominal
conditions. Run timing/profile commands with host power-query access and
require the corrected guard to pass before and after samples.

Phase 36 baseline qualification remains: format, lint, 320 Crystal specs,
21 prebuilt specs, the release benchmark and JSON Rust contracts, and the
callback contract pass. The additional mixed-action characterization
spec is separate pending work for the lexer experiment; the expanded
working-tree suite passes 321 specs. Saved release
binaries and profiling/control scripts are under `temp/phase36/`. No
qualified Phase 36 profiles or timings have been collected yet.

## Queue

[Phase 36](generated_lexer_performance.md#phase-36-profile-the-retained-public-short-token-path)
profiles the retained four-byte lexer after ruling out eight-byte forced
inlining as an overall improvement.
