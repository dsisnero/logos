require "../src/logos"

Logos.define WinnerBenchmarkToken do
  token "x", :Literal, priority: 4
  regex "[xyz]", :Letter
  regex "[zq]", :Other
end

@[Logos::Token(:Literal, "x", priority: 4)]
@[Logos::Regex(:Letter, "[xyz]")]
@[Logos::Regex(:Other, "[zq]")]
enum AnnotatedWinnerBenchmarkToken
  Literal
  Letter
  Other
end
logos_derive(AnnotatedWinnerBenchmarkToken)

def scan(type, input, expected)
  lexer = type.lexer(input)
  count = 0
  lexer.each do |result|
    raise "unexpected token" unless result.unwrap == expected
    raise "unexpected span" unless lexer.span == (count...count + 1)
    count += 1
  end
  raise "wrong count" unless count == input.bytesize
  count
end

def measure(type, mode, count)
  char, name = case mode
               when "single"  then {"y", "Letter"}
               when "overlap" then {"x", "Literal"}
               when "tie"     then {"z", "Letter"}
               else                raise "expected single, overlap, or tie"
               end
  input = char * count
  expected = type.parse(name)
  scan(type, char, expected)
  GC.collect
  allocated = GC.stats.total_bytes
  start = Time.instant
  count = scan(type, input, expected)
  elapsed = Time.instant - start
  bytes = GC.stats.total_bytes - allocated
  puts "#{count} #{elapsed.total_milliseconds} #{bytes}"
end

count = ARGV[2].to_i
raise "expected a positive count" unless count > 0
case ARGV[0]
when "dsl"       then measure(WinnerBenchmarkToken, ARGV[1], count)
when "annotated" then measure(AnnotatedWinnerBenchmarkToken, ARGV[1], count)
else                  raise "expected dsl or annotated"
end
