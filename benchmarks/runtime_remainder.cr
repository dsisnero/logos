require "../src/logos"

Logos.define RuntimeRemainderToken do
  regex "[a-z]+", :Word
  skip_regex "[ ]+"
end

def consume(source : String) : Int32
  count = 0
  lexer = RuntimeRemainderToken.lexer(source)
  lexer.each { |token| count += lexer.span.size if token.unwrap == RuntimeRemainderToken::Word }
  count
end

size = ARGV.fetch(0, "8000").to_i
source = "a " * size
consume("a ")
GC.collect
allocated = GC.stats.total_bytes
started = Time.instant
count = consume(source)
elapsed = Time.instant - started
bytes = GC.stats.total_bytes - allocated
raise "bad count" unless count == size
puts "#{size} #{count} #{elapsed.total_milliseconds} #{bytes}"
