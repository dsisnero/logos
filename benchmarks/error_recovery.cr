require "./benchmark_token"
require "../temp/generated_benchmark_token"

define_benchmark_token(RuntimeErrorBenchmarkToken)

def scan_errors(token_type, input : String) : Int32
  count = 0
  lexer = token_type.lexer(input)
  lexer.each do |result|
    raise "unexpected error stream" unless result.error? && lexer.span == (count * 2...count * 2 + 2)
    count += 1
  end
  count
end

mode = ARGV[0]
size = ARGV[1].to_i
input = "é" * size
raise "missing generated matcher" unless BenchmarkToken.precompiled_dfa?
type = case mode
       when "generated" then BenchmarkToken
       when "runtime"   then RuntimeErrorBenchmarkToken
       else                  raise "expected generated or runtime"
       end
scan_errors(type, "é")
GC.collect
allocated = GC.stats.total_bytes
started = Time.instant
count = scan_errors(type, input)
elapsed = Time.instant - started
bytes = GC.stats.total_bytes - allocated
raise "wrong error count" unless count == size
puts "#{count} #{elapsed.total_milliseconds} #{bytes}"
