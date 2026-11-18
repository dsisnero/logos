require "../src/logos"

Logos.define PrefixBenchmarkToken do
  token "x", :Literal, priority: 4
  regex "[xy]", :Letter
end

def check_next(lexer, expected, index)
  result = lexer.next
  raise "unexpected token" unless result.is_a?(Logos::Result) && result.unwrap == expected
  raise "unexpected span" unless lexer.span == (index...index + 1)
end

def live_bytes
  stats = GC.stats
  stats.heap_size.to_i64 - stats.free_bytes.to_i64
end

mode = ARGV[0]
count = ARGV[1].to_i
raise "expected a positive count" unless count > 0
char = case mode
       when "single", "short" then "y"
       when "overlap"         then "x"
       else                        raise "expected single, overlap, or short"
       end
expected = char == "x" ? PrefixBenchmarkToken::Literal : PrefixBenchmarkToken::Letter
short = mode == "short"
input = short ? char : char * count
check_next(PrefixBenchmarkToken.lexer(char), expected, 0)
# Keep cursors reachable across collection to measure the cost per live cursor.
lexers = Array.new(short ? count : 1) { PrefixBenchmarkToken.lexer(input) }
GC.collect
before_live = live_bytes
allocated = GC.stats.total_bytes
started = Time.instant
lexers.each do |lexer|
  (short ? 1 : count).times { |index| check_next(lexer, expected, index) }
end
elapsed = Time.instant - started
bytes = GC.stats.total_bytes - allocated
GC.collect
retained = live_bytes - before_live
raise "wrong final cursor" unless lexers.all? { |lexer| lexer.offset == input.bytesize }
puts "#{count} #{elapsed.total_milliseconds} #{bytes} #{retained}"
