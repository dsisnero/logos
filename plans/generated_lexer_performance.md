# Bringing the prebuilt Crystal lexer within 2× of Rust

**In progress. Phase 35 is complete. Start with Phase 36.**
Success means the public, generated Crystal lexer takes at most twice the elapsed
time of vendored Logos v0.16.1
(`c7d40fa`) on **each** of the three matched workloads below. This target
applies to steady-state lexing with the existing API. Runtime regex
construction, callbacks and other grammars have separate controls. Feasibility
is open.

## What the current scanner spends its work on

Lower-load measurements on November 19, 2026, Crystal baseline `3aac934`.
Seconds are wall-time means. Ratios are medians of 12 paired Crystal/Rust
measurements. The budget is twice the Rust mean at these round counts.

| Workload | Rounds | Rust | Crystal public | Ratio | Public budget |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default, 8-byte identifier | 6,000 | 0.078 | 0.577 | 7.44× | 0.156 s |
| 256-byte identifier | 500 | 0.030 | 0.375 | 12.46× | 0.060 s |
| Alternating 8 and 256 bytes | 1,000 | 0.038 | 0.436 | 11.50× | 0.076 s |

Replaying the generated transition, EOI and winner tables over 1,000 default
lines gives 39,999 iterations over 22,000 bytes. There are 9,000 starts
including skips, for 5,000 emitted tokens. The delayed DFA can inspect a byte
to establish a winner and take another transition to discover it is done.
The next token then starts at the winning end. After either punctuation byte
in this grammar, every possible following byte and EOI confirms the same
one-byte token. This is an opportunity to prove the return at generation time.

On the 256-byte workload, 255,000 of 287,999 iterations start in the same
identifier self-loop state. These are interpreter counts from the current
table, not cycle estimates. The phase 20 bulk-loop experiment brought public
long time to 0.109 s in a separate run, while slowing default by 9.3%.
The remaining long budget is about 0.060 s. Another entry threshold has
little justification. [Prior experiments and controls](performance_experiments.md#phases-20-and-21-lower-load-rerun)

Crystal already borrows a byte slice and precomputes a single winner for this
matcher. Its resolved loop still performs a byte-class lookup, dependent
transition lookup and winner lookup per step. Vendored Rust emits byte
comparisons or tables at forks and generates a membership loop specifically
for a repeating state. It checks a block once, then advances to the first
nonmember. These differences motivate the following experiments.
[Crystal generator](../src/logos_codegen.cr) · [Rust forks](../logos_rust/logos-codegen/src/generator/fork.rs) · [Rust fast loops](../logos_rust/logos-codegen/src/generator/fast_loop.rs)

## Phase 22. Reproducible Rust comparison and feasibility controls

**Complete.** The checked-in harness qualifies all three byte streams and
both consumers. The fixture-specific scanner passed the same stream contract.
See [the measured baselines and profiles](performance_experiments.md#phase-22-matched-vendor-workloads-and-feasibility-control).

1. Extend `benchmarks/rust/src/main.rs` to build the same long and mixed
   sources as `benchmarks/benchmark_token.cr`. First add a failing check
   comparing the actual input bytes for each mode. All modes produce the
   same token count, so the current count check would miss a wrong workload.
   Extend `benchmarks/verify_release.sh` to exercise both implementations.
2. Run `make benchmark-release`. Use `python3 benchmarks/compare_pairs.py
   RUST_BINARY CRYSTAL_BINARY --pairs 12 --rounds 6000` with paths from the
   release build. Repeat with `LOGOS_BENCH_IDENTIFIER_BYTES=256` and 500
   rounds, then `LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256` and 1,000 rounds.
   Clear both variables before switching modes. Extend rounds for a second
   confirmation so even Rust runs for at least half a second per sample.
3. Compare public token counting and a second matched consumer that folds
   token identity, error and span into a checksum in both languages.
   Check checksums and exact fixture streams before timing. This tests how
   much the compiler can elide when only the token count escapes.
4. In scratch, build a straight-line Crystal scanner for this fixed grammar
   behind the existing matcher signature. Cover keyword prefixes, skips and
   failed bytes. Compare it through the same public lexer, and separately
   through the matcher-only driver. Sample the release binaries with longer
   runs. Record scanner, cursor/action and caller samples, plus hot-loop
   assembly where inlining obscures attribution. The fixture-specific scanner
   estimates headroom and belongs only in the experiment.
   [Crystal release profiling guidance](https://crystal-lang.org/reference/1.22/guides/performance.html)

**Exit.** Commit a reproducible cross-language harness and a baseline for both
consumers. If even the straight-line scanner misses the budget, record its
largest measured cost and revise the phase order before building a backend.

## Phase 23. Generate state-local loops for repeating byte classes

**Complete.** The generator now emits a four-byte membership loop for proven
terminal runs at token entry. Both consumers improved on all three workloads.
See [the scalar, bulk and Rust comparisons](performance_experiments.md#phase-23-state-local-loops-for-repeating-byte-classes).

1. Start with the scalar state-local loop and measure it independently.
   Derive a direct byte-membership table or range test once from the DFA.
   Enter from the proven incoming edge and stay inside the generated loop
   until membership fails. Preserve the prior winner and record its exact
   delayed offset on exit. Resume at the first unconsumed byte. Keep ambiguous
   matches and complex cycles on the general path.
2. Test a four-byte version against that scalar control. Guard the full block
   using remaining length, handle each exit lane and finish the tail scalarly.
   Inspect release assembly for per-byte class/transition loads and repeated
   bounds checks. Keep the faster qualified variant. The earlier experiments
   charged every state for detecting a self-loop and mapped each byte to a
   class before testing membership.
3. Test lengths 0–9 and 255–257, nonzero starts, all exit lanes, EOF,
   keyword-to-identifier changes, skip runs, binary input and UTF-8 errors.
   Compare against both the checked scanner and the vendor stream. Time all
   three workloads and record generated text size for a larger grammar.

## Phase 24. Prove terminal matches and return early

**Complete.** Proven one-byte entries share the run dispatch and return
immediately. Extending prefixes use the general table scanner. The default
workload avoids 6,000 general DFA iterations per round.
[Qualification results](performance_experiments.md#phase-24-one-byte-terminal-returns).

1. In the generated-matcher specs, compare optimized and checked paths for
   one-byte punctuation, prefix pairs such as `=` and `==`, keyword/identifier
   overlap, a failed longer prefix, trailing UTF-8, binary bytes and EOF.
   Add a generator contract showing an eligible terminal uses the shortcut
   and an extendible token still uses the checked path.
2. In `src/logos_codegen.cr`, start with single-winner resolved tables.
   Infer terminal returns from all byte successors **and EOI**, including the
   delayed acceptance position. Prove that every continuation yields the same
   winner and length and cannot yield a later match. Emit the shortcut at
   eligible token entry branches. Keep the table walker for unproved paths.
   Derive eligibility from the graph so changing a token declaration changes
   the emitted code automatically.
3. Differentially compare match ID, width, miss width and nil at every starting
   offset on short exhaustive inputs over representative byte classes.
   Check that the short workload executes fewer transitions, then measure
   public time. A smaller transition count alone does not qualify the change.

## Phase 25. Reduce the measured public lexer cost

**Complete.** Profiles identified the public lex method as the largest cost
on default input. The generated single-winner path now handles callback-free
rules directly. Both longer mixed checksum comparisons were effectively flat.
[Phase 25 results](performance_experiments.md#phase-25-public-dispatch-for-generated-plain-tokens-and-skips).

The Phase 22 scalar control took 0.201 s in the default scanner-only driver
and 0.388 s through the public count consumer. In the public profile, 46%
of samples landed directly in the lex method and 7% in checked bump.
Re-measure after the scanner work. Inspect the plain-token and callback-free
skip paths together, since 4,000 of the 9,000 matches per round are skips.

1. Exercise `src/logos/lexer.cr` and `src/logos/define_macro.cr` through
   ordinary tokens, consecutive skips and the existing callback benchmark.
   Record allocation deltas and samples for validation, callback dispatch
   and result construction. Select the largest observed public-path cost.
2. If validation dominates, try validating advances against cached source
   bytes. Preserve signed callback bumps, overflow/out-of-range handling,
   String codepoint boundaries, binary positions and custom matcher widths.
   If repeated skip dispatch dominates, prototype consuming proven
   callback-free skips inside generated code. A skip callback can inspect or
   advance the lexer and must still run with the exact span and extras.
3. Add a failing characterization for the selected path and run the callback
   stream oracle including errors and payloads. Compare a single change
   against the post-scanner baseline. Close the phase with profiling evidence
   if the potential gain is too small.

## Phase 26. Qualify the backend and publish its measured scope

**Complete.** On the shipped JSON file the current scanner took 15% less
wall time than the table scanner. Crystal still took 5.31× Rust time for
counts and 4.93× for checksums. Generated source grew 1.4%. Median clean
consumer build times were within 0.2 s. The fixture supports keeping the
current backend and investigating quoted-string scanning.
[Phase 26 results](performance_experiments.md#phase-26-cross-grammar-qualification).

## Phase 27. Accelerate repeated DFA states inside quoted tokens

**Complete.** The resolved scanner now skips repeated nonaccepting states
with the four-byte membership loop. On shipped JSON the longer series took
2.04× Rust time for count and 1.90× for checksum.
[Phase 27 results](performance_experiments.md#phase-27-byte-loops-inside-nonaccepting-states).

1. Use the shipped JSON release contract as the public oracle. Add a red
   characterization for an interior self-loop in the generated matcher and
   differential specs against the table scanner. Exercise every exit byte,
   zero through five repeated bytes and longer runs, escaped quotes, UTF-8,
   binary sources, nonzero starts and EOF after an incomplete escape. Check
   winner, end, error span and earlier accepting prefixes.
2. In `src/logos_codegen.cr`, inspect resolved transition rows and winner
   metadata. Start with a nonaccepting interior state whose repeated
   transition cannot update the saved winner. Reuse the byte membership
   loop and resume the table scanner at the first unconsumed exit byte.
   Preserve its EOI transition and fallback. Rust uses the same
   first-unconsumed-byte convention in
   `logos_rust/logos-codegen/src/generator/fast_loop.rs`.
3. Measure count and checksum against Phase 26 and vendored Rust on both
   grammars, including the short-token control. Record text and generated
   sizes. Keep the optimization only for a repeatable public gain with no
   reproducible regression. The resolved DFA already exposes these edges,
   so the first prototype belongs in Logos.

## Phase 28. Specialize keyword and identifier forks

**Complete.** The generated lexer scans a proven identifier run once and
checks keyword spelling only at the literal length. On AC power the longer
short-token series reduced count time by 12.6%. The separate short checksum
confirmation was flat. [Phase 28 measurements](performance_experiments.md#phase-28-keyword-and-identifier-forks).

1. Compare `logos_rust/logos-codegen/src/generator/fork.rs` and the resolved
   Crystal rows reached from a shared keyword/identifier prefix. Prototype
   a bounded sequence of byte tests at token entry for a proven fork. Use
   the existing scanner for ambiguous or unproved branches.
2. Start with a red generation check and a differential stream covering
   `l`, `le`, `let`, `let9`, a second competing keyword, Unicode and binary
   exit bytes, EOF, explicit priorities and nonzero offsets. Exact keyword
   recognition must preserve longest match and the identifier fallback.
3. Compare current, candidate and vendored Rust on both consumers of the
   short, long, mixed and JSON inputs. Record generated size and executable
   text. Keep the specialization only for repeatable public improvement
   beyond noise without a reproducible regression on the other inputs.

## Phase 29. Reduce repeated public dispatch for skipped tokens

**Complete.** Inlining the DSL lex method for grammars with callback-free
skips lets LLVM compile the restart into the iterator loop. Longer short
runs reduced count time by 13.8% and checksum time by 31.7%.
[Phase 29 measurements](performance_experiments.md#phase-29-restart-after-plain-skips-inside-the-iterator-loop).

The original short workload emits 5,000 tokens across 9,000 matches,
including 4,000 whitespace skips. Vendored Logos restarts the generated
scanner from the root after a skip in
`logos_rust/logos-codegen/src/generator/leaf.rs`. Crystal returns to
`Lexer#next` and calls the token's lex method again.

1. Profile the current short consumer and compare it with matched
   punctuation inputs with and without whitespace. Measure how much time
   the extra skip dispatch can save before changing the public path.
2. Prototype a restart for proven callback-free generated skips. Characterize
   leading, repeated and final skips, error and EOF spans, `Bytes` and
   `String`, saved payloads, debug tracing and matcher replacement.
   Preserve the public behavior of direct `Token.lex` calls. Route callbacks,
   unresolved winners and custom registrations through their existing paths.
3. Measure count and consuming checksums on short, long, mixed and shipped
   JSON inputs. Compare callback controls and code size. Retain the change
   only for a repeatable public gain on the skip-heavy input and no
   reproducible regression on the others.

## Phase 30. Qualify a compact result for resolved generated matchers

**Complete.** Both compact-result implementations slowed the public short-token workload.
[Phase 30 measurements](performance_experiments.md#phase-30-compact-matcher-returns).

After Phase 29, the short-count profile placed 988 of 1,524 main-thread
samples in `Lexer#next` (including inlined action and cursor work) and 479
in the registered matcher. The arm64 caller receives the general match
result in four registers and tests its outer and pattern-ID tags. A resolved
single-winner DFA only needs to convey a hit, a failed prefix or a miss.
The profile identifies the call boundary but does not isolate its cost.

1. Compare the emitted single-winner path in `src/logos_codegen.cr` with
   Rust's winner-to-action transition in `generator/leaf.rs`. Prototype a
   compact result for this path and measure it through the public iterator
   and scanner-only driver. Inspect the actual return convention before
   attributing a timing difference to the smaller representation.
2. Add red/green differential tests for a hit at EOF, a miss at the current
   offset, a nonempty failed prefix, UTF-8 and binary errors, skips and
   payload callbacks. Keep general and legacy registrations functional.
   Validate the binding and observe replacement on the same live lexer.
   Preserve debug output and single-call-per-offset behavior.
3. Compare short, long, mixed, JSON and callback workloads against Phase 29
   using both public consumers and verified AC power. Record executable text,
   generated source size and the longer Rust comparisons. Keep the change
   only for a repeatable public gain without a reproducible regression.

## Phase 31. Qualify checked cursor advancement on generated hits

**Complete.** Keep the Phase 30 cursor implementation. [Measurements](performance_experiments.md#phase-31-checked-cursor-advancement).

Generated hits and skips advance the cursor once per match. The Phase 29
baseline counted 231 of 1,298 main-thread samples in `Lexer#bump`. After
inlining, cursor work shares the iterator frame with other operations, so
the earlier percentage is not a predicted speedup.

1. Inspect the release instructions for the current hit path in
   `src/logos/lexer.cr` and `String#boundary?` in `src/logos/source.cr`.
   Compare with `logos_rust/src/lexer.rs::bump` and the string and byte
   boundary checks in `logos_rust/src/source.rs`. Confirm which index and
   boundary checks survive compilation. Use dense punctuation and spaced
   punctuation to isolate per-match costs.
2. Start with a failing characterization for the proposed checked path.
   Exercise zero, signed backward bumps allowed by Crystal, overflow,
   out-of-bounds widths, start and EOF, every UTF-8 continuation position,
   binary offsets and a replacement matcher returning an invalid width.
   Check the exception and the original span. Prototype one change that
   reuses an already validated position without weakening those checks.
3. Compare public counts and checksums with the Phase 30 production baseline
   and vendored Rust. Include short, long, mixed, callback and JSON controls.
   Confirm close results in a longer AC-powered series. Commit the checked
   implementation only if the public gain repeats without a regression.

## Phase 32. Keep binding validation out of the generated iterator loop

**Complete.** Retain the existing binding validation. [Measurements](performance_experiments.md#phase-32-out-of-line-prebuild-binding-validation).

1. Inspect the release body of `Lexer#next` for the benchmark token and
   shipped JSON. Identify the instructions that construct manifest metadata
   and call binding validation. Separate the cost on the first token from
   the cost on subsequent tokens. Rust generates the actions at build time
   in `logos-codegen/src/generator/leaf.rs`. Crystal additionally checks
   that a prebuilt matcher still describes the active token declaration.
2. Prototype keeping metadata construction and validation in an out-of-line
   method. Keep the identity check in the iterator so a replacement
   registration is observed immediately. Exercise a matching binding,
   a mismatching replacement on a live lexer, and recovery with the original
   binding. Assert exact errors and spans before and after replacement.
3. Compare iterator text size and warm public short-token, long, mixed,
   JSON and callback timings against the retained Phase 31 baseline.
   Measure first-token latency separately from the warm loop. Retain the
   change only for a repeatable public gain without a regression.

## Phase 33. Pack repeating-state byte tests into shared lookup tables

**Complete.** Keep one byte per membership test. [Measurements](performance_experiments.md#phase-33-packed-byte-membership-tables).

Crystal currently emits a 256-byte membership row per distinct run in
`src/logos_codegen.cr`. The short benchmark has three rows and JSON has
two. Vendored Rust's `add_test_to_lut` and `render_luts` in
`logos-codegen/src/generator/mod.rs` encode up to eight membership tests
in each table byte. Test that representation with the existing Crystal
four-byte loop so the comparison changes one thing at a time.

1. Verify the bit assignment and ninth-row rollover against the vendored
   generator. Characterize overlapping and duplicate rows, all 256 input
   bytes, an empty input, and exits just before and after the four-byte
   loop boundary. Compare complete hits and failed-prefix widths with the
   checked table scanner at nonzero offsets.
2. Emit the table offset and bit mask for each proven entry, keyword fork
   and interior run. Preserve the existing general DFA fallback. Verify
   the generated source, binary size, and compiled byte-test instructions.
3. Measure scanner-only and public counts and checksums on short, long
   and mixed inputs, with JSON, callbacks and punctuation controls.
   Confirm a public improvement in longer AC-powered pairs before adopting
   the packed tables. Record any code-size gain separately.

## Phase 34. Qualify the vendor's eight-byte run loop

**Complete.** Retain the four-byte generated loop. [Measurements](performance_experiments.md#phase-34-eight-byte-run-loops).

1. Compare the four-byte `scan_run` emitted by `src/logos_codegen.cr` with
   `fast_loop_macro(8)` in vendored `logos-codegen/src/generator/mod.rs`
   and its scalar tail in `generator/fast_loop.rs`. Change only the block
   width in the retained Phase 33 generator. Inspect the release instructions
   and record how many bounds checks and conditional byte tests remain.
2. Exercise exits at each lane of two consecutive eight-byte blocks, EOF
   on both sides of the block boundary, nonzero starts, binary input, and
   an unterminated interior run with a saved winner. Compare complete
   results and failed-prefix widths with the checked scanner.
3. Benchmark the scanner and the public lexer on identifier lengths around
   eight and sixteen, then repeat short, 256-byte, mixed, JSON, callback
   and punctuation controls against baseline and Rust. Retain a change
   only for a repeatable public gain without a reproducible regression.

## Phase 35. Isolate the cost of calling the generated run loop

**Complete.** Retain the four-byte loop. Forced inlining removes the helper
calls but does not repeat a public short-token gain over the shipped loop.
[Phase 35 measurements](performance_experiments.md#phase-35-inlining-the-eight-byte-run-loop).

Phase 34 changed LLVM's inlining decision as well as the block width. In
the short benchmark the four-byte loop compiled into its callers. The
eight-byte loop compiled into a shared function with four call sites. The
vendored Rust fast loop is expanded as a macro at each selected state.

**Start here after a reset.** Use `96c1022` on local `main` as the
performance baseline. Run `make lint` and `make test` first (320 specs).
The [Phase 34 measurements](performance_experiments.md#phase-34-eight-byte-run-loops)
are the reference for interpreting the new measurements. Rebuild each variant
with the same Crystal compiler, release flags and locked Rust dependencies.

| Build | Change in `src/logos_codegen.cr` → `emit_run_scanner` | Question |
| --- | --- | --- |
| A | Shipped four-byte loop, automatic inlining | What does the user get today? |
| B | Change the block guard and increment to eight and test offsets 0 through 7 in order | Does the Phase 34 regression reproduce on this machine? |
| C | Take B and emit `@[AlwaysInline]` immediately above the generated `private def self.scan_run` | What does removing the helper calls change at the same width? |

1. **Build and save each variant before editing the next.** Run these commands
   from the repo root for each build. Substitute `B` or `C` in the first line.
   The make targets overwrite the same output paths on every invocation.

   ```sh
   variant=A
   out="temp/phase35/$variant"
   mkdir -p "$out"
   make test-prebuilt
   make benchmark-release benchmark-json-release
   crystal eval 'require "./benchmarks/generated_callbacks"; ActionBenchmarkToken.write_prebuild_manifest(STDOUT, resolve_priorities: true)' > "$out/callback.json"
   crystal run src/logos_codegen.cr -- --manifest "$out/callback.json" --out temp/generated_action_benchmark_token.cr
   crystal build --release -Daction_benchmark benchmarks/generated_callbacks.cr -o "$out/callbacks"
   "$out/callbacks" --contract
   cp temp/benchmark-crystal temp/benchmark-matcher-only temp/generated_benchmark_token.cr temp/generated_json_lexer.cr "$out/"
   cp temp/json-qualification/crystal "$out/json"
   ```

   Expect 21 prebuilt specs and passing Rust token-stream and JSON contracts.
   The red test used in Phase 34 omits lane seven and fails on a padded exit
   in `spec/fixtures/generated_many_runs.cr`. Its retained coverage also
   checks EOF and saved winners in `spec/logos/codegen_priority_spec.cr`.

2. **Verify the change reached the binary.** Disassemble each saved
   scanner and JSON binary with `llvm-objdump -d`. Inspect calls from the
   generated matcher to `scan_run`. Phase 34's benchmark scanner had zero
   calls in A and four in B. Verify C's call count before attributing any
   timing change to inlining. Record matcher and executable text sizes.

3. **Measure and decide.** Start with public short-token counts and
   `--checksum` at 6,000 rounds, then confirm at 24,000. Compare C/B to
   isolate inlining at eight bytes and C/A to decide whether to ship it.
   Warm each binary twice, rotate all six A/B/C orders and reuse
   `benchmarks/compare_pairs.py`'s `measure` function. It verifies output
   and checks power before and after each sample. Discard an incomplete
   round if thermal state changes. Use the Phase 34 width sweep, 256-byte
   and mixed inputs, scanner-only, JSON, callback and punctuation controls.
   Compare the public winner separately with vendored Rust on the same host.

4. **Close one phase.** Ship C only if a public gain repeats against A and
   the controls show no reproducible regression. Otherwise retain A and
   record what C/B established. Run the gates below, update the experiment
   ledger, inventory and **Where we are**, and commit locally on `main`.
   Select the following feature from the measured result.

## Phase 36. Profile the retained public short-token path

**In progress.** The baseline and mixed-action characterization pass.
[Phase 36a](performance_experiments.md#phase-36a-reject-inaccessible-macos-thermal-queries)
repairs a power guard that accepted sandbox permission errors. Profiling
must run with host process/power-query access and nominal thermal state.
No lexer candidate has been applied. The historical Phase 35 timing
qualification is unverified; retain the four-byte production emitter.

Phase 35 removed the eight-byte helper calls without a repeatable public
gain over the four-byte baseline. Wider blocks are not the next production
change. Identify a measured cost in the retained implementation first.

1. Set `CRYSTAL_CACHE_DIR="$PWD/temp/phase11-prebuilt"` for gates (the
   default user cache can be read-only in the sandbox). Build and save the
   shipped four-byte release binaries using the Phase 35 recipe. Profile
   public counts and consuming checksums at 24,000 rounds,
   plus the scanner-only driver. Inspect the generated matcher and public
   iterator instructions; distinguish inclusive samples from costs inside
   inlined frames. Compare dense and spaced punctuation to separate run
   scanning from per-token and skip work.
2. Select one concrete cost with measurable headroom, verify its semantics
   against pinned Rust, and add behavioral coverage before prototyping.
   Record the selected change and its acceptance criteria here before
   implementation. Do not infer a speedup from sample percentages alone.
3. Compare the candidate with the saved four-byte baseline and separately
   with Rust. Use count and checksum consumers, short/long/mixed inputs,
   JSON, callbacks and punctuation controls. Confirm a public gain in
   longer AC-powered pairs and reject reproducible control regressions.
   Finish with the standard gates, ledgers, plan update and one commit.

## Decision and handoff after each phase

- Build serially on the shared machine. Warm each binary twice and alternate
  execution order. Record revisions, compiler flags, rounds, byte and token
  counts, wall and process CPU ratios, dispersion, binary text size and raw
  sample location. Run candidate vs current Crystal and public candidate vs
  Rust separately. Keep diagnostic counters out of timed executables.
- Proposed decision rule: keep an optimization with a repeatable public
  gain beyond measured run-to-run noise and no reproducible regression on
  another primary workload. Repeat close calls in a second quiet session.
  Claim 2× only when each paired public wall ratio is at most 2.0 in both
  confirmation sessions. Publish checksum-consumer ratios alongside it.
- For each implementation phase, run focused red/green specs, then
  `make format`, `make lint`, `make test`, `make test-prebuilt` and
  `make benchmark-release`. Record results and rejected candidates in the
  experiment ledger, refresh parity dispositions and the next phase, and
  commit one qualified feature or experiment at a time.
