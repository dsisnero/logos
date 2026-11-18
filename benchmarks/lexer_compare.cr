require "./benchmark_token"

{% if flag?(:precompiled) %}
  require "../temp/generated_benchmark_token"
{% end %}

SOURCE = benchmark_source
ROUNDS = ENV.fetch("LOGOS_BENCH_ROUNDS", "10").to_i

count = 0
ROUNDS.times do
  lexer = BenchmarkToken.lexer(SOURCE)
  while token = lexer.next
    break if token.is_a?(Iterator::Stop)
    count += 1
  end
end
puts count
