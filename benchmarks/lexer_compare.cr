require "./benchmark_token"

{% if flag?(:precompiled) %}
  require "../temp/generated_benchmark_token"
{% end %}

SOURCE = benchmark_source
ROUNDS = ENV.fetch("LOGOS_BENCH_ROUNDS", "10").to_i

def stream_checksum(source : String) : UInt64
  lexer = BenchmarkToken.lexer(source)
  digest = 0_u64
  loop do
    result = lexer.next
    break if result.is_a?(Iterator::Stop)
    tag = if result.ok?
            case result.unwrap
            when BenchmarkToken::Let        then 1
            when BenchmarkToken::Equals     then 2
            when BenchmarkToken::Semicolon  then 3
            when BenchmarkToken::Identifier then 4
            when BenchmarkToken::Integer    then 5
            else                                 raise "unexpected emitted token"
            end
          else
            0
          end
    span = lexer.span
    digest = ((digest &* 31 &+ tag.to_u64) &* 31 &+ span.begin.to_u64) &* 31 &+ span.end.to_u64
  end
  digest
end

case ARGV.first?
when "--source"
  print SOURCE
when "--checksum"
  source = ARGV[1]? || SOURCE
  total = 0_u64
  ROUNDS.times { total &+= stream_checksum(source) }
  puts total
else
  count = 0
  ROUNDS.times do
    lexer = BenchmarkToken.lexer(SOURCE)
    while token = lexer.next
      break if token.is_a?(Iterator::Stop)
      count += 1
    end
  end
  puts count
end
