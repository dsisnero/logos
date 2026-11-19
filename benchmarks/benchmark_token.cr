require "../src/logos"

macro define_benchmark_token(name)
  Logos.define {{ name }} do
    skip_regex "[ \t\r\n]+", :Whitespace
    token "let", :Let
    token "=", :Equals
    token ";", :Semicolon
    regex "[A-Za-z_][A-Za-z0-9_]*", :Identifier
    regex "[0-9]+", :Integer
  end
end

define_benchmark_token(BenchmarkToken)

# Keep 1,000 lines per round. A mixed workload alternates the original line
# with a long identifier so short and long runs share the same scan.
def benchmark_source : String
  line = {{ read_file(__DIR__ + "/lexer_compare_input.txt") }}
  mixed_bytes = ENV["LOGOS_BENCH_MIXED_IDENTIFIER_BYTES"]?
  identifier_bytes = (mixed_bytes || ENV["LOGOS_BENCH_IDENTIFIER_BYTES"]?).try(&.to_i)
  return line * 1_000 unless identifier_bytes
  raise "identifier width must be positive" unless identifier_bytes > 0

  long_line = line.sub("variable", "x" * identifier_bytes)
  mixed_bytes ? (line + long_line) * 500 : long_line * 1_000
end
