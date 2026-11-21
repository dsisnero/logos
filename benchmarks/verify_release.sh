#!/usr/bin/env bash
set -euo pipefail

contract=$1
crystal=$2
rust=$3
matcher_only=$4

# Exercise keyword priority, UTF-8 errors, skipped input and EOF.
IFS= read -r benchmark_line < benchmarks/lexer_compare_input.txt
cases=("$benchmark_line"$'\n' 'letter let let1 _a 0;' 'l le let let9 let_ lett LET leté' 'é = ? 99' 'let é😃?é' '' $' \n\t')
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

check_checksum() {
  local crystal_sum rust_sum
  crystal_sum=$(LOGOS_BENCH_ROUNDS=1 "$crystal" --checksum "$@")
  rust_sum=$(LOGOS_BENCH_ROUNDS=1 "$rust" --checksum "$@")
  if [[ $crystal_sum != "$rust_sum" ]]; then
    printf 'Checksum mismatch: Crystal %s, Rust %s\n' "$crystal_sum" "$rust_sum" >&2
    exit 1
  fi
}

for source in "${cases[@]}"; do
  check_checksum "$source"
done

unset LOGOS_BENCH_IDENTIFIER_BYTES LOGOS_BENCH_MIXED_IDENTIFIER_BYTES
for mode in default long mixed; do
  (
    case $mode in
      long) export LOGOS_BENCH_IDENTIFIER_BYTES=256 ;;
      mixed) export LOGOS_BENCH_MIXED_IDENTIFIER_BYTES=256 ;;
    esac
    for binary in "$crystal" "$rust" "$matcher_only"; do
      check_count "$binary"
    done
    "$crystal" --source > temp/benchmark-crystal.input
    "$rust" --source > temp/benchmark-rust.input
    cmp temp/benchmark-crystal.input temp/benchmark-rust.input
    case $mode in
      default) expected_bytes=22000 ;;
      long) expected_bytes=270000 ;;
      mixed) expected_bytes=146000 ;;
    esac
    [[ $(wc -c < temp/benchmark-crystal.input) -eq $expected_bytes ]] || {
      echo "Wrong $mode benchmark input length" >&2
      exit 1
    }
    check_checksum
  )
done
printf 'Release input, token, span, EOF, count and checksum contract passed\n'
