#!/usr/bin/env bash
set -euo pipefail

contract=$1
crystal=$2
rust=$3
matcher_only=$4

# Exercise keyword priority, UTF-8 errors, skipped input and EOF.
IFS= read -r benchmark_line < benchmarks/lexer_compare_input.txt
cases=("$benchmark_line"$'\n' 'letter let let1 _a 0;' 'é = ? 99' 'let é😃?é' '' $' \n\t')
# Exercise a long accepting run both at EOF and before a final dead byte.
printf -v long_identifier '%0256d' 0
long_identifier=${long_identifier//0/x}
cases+=("let $long_identifier" "let $long_identifier?" "let short = 12; let $long_identifier = 34; let short = 56;")
"$contract" --spans "${cases[@]}" > temp/benchmark-crystal.spans
"$rust" --spans "${cases[@]}" > temp/benchmark-rust.spans
diff -u temp/benchmark-rust.spans temp/benchmark-crystal.spans

check_count() {
  local binary=$1 count
  count=$(LOGOS_BENCH_ROUNDS=1 "$binary")
  if [[ $count != 5000 ]]; then
    printf '%s emitted %s tokens, expected 5000\n' "$binary" "$count" >&2
    exit 1
  fi
}

unset LOGOS_BENCH_IDENTIFIER_BYTES LOGOS_BENCH_MIXED_IDENTIFIER_BYTES
for binary in "$crystal" "$rust" "$matcher_only"; do
  check_count "$binary"
done
for binary in "$crystal" "$matcher_only"; do
  LOGOS_BENCH_IDENTIFIER_BYTES=256 check_count "$binary"
  LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256 check_count "$binary"
done
printf 'Release token, span, EOF and count contract passed\n'
