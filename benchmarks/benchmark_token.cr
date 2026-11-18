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

# Use longer identifiers to exercise repeated accepting transitions while
# retaining the same token count and whitespace per round.
def benchmark_source : String
  line = {{ read_file(__DIR__ + "/lexer_compare_input.txt") }}
  identifier_bytes = ENV["LOGOS_BENCH_IDENTIFIER_BYTES"]?.try(&.to_i)
  if identifier_bytes
    raise "LOGOS_BENCH_IDENTIFIER_BYTES must be positive" unless identifier_bytes > 0
    line = line.sub("variable", "x" * identifier_bytes)
  end
  line * 1_000
end
