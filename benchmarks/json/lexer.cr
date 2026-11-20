require "../../examples/lexers/json"
require "../../temp/generated_json_lexer"

raise "expected strict prebuild" unless Logos.generated_matcher_binding?("Token")

# Keep the exhaustive wire-tag switch identical to the timed Rust consumer.
# ameba:disable Metrics/CyclomaticComplexity
def consume(source : String, stream : Bool) : UInt64
  lexer = Token.lexer(source)
  digest = 0_u64
  lexer.each do |result|
    payload = "-"
    value = 0_u64
    tag = if result.ok?
            token = result.unwrap
            case token
            when .boolean?
              boolean = result.payload_for!(Token::Boolean, Bool)
              value = boolean ? 1_u64 : 0_u64
              payload = boolean.to_s if stream
              1
            when .brace_open?    then 2
            when .brace_close?   then 3
            when .bracket_open?  then 4
            when .bracket_close? then 5
            when .colon?         then 6
            when .comma?         then 7
            when .null?          then 8
            when .number?
              value = result.payload_for!(Token::Number, Float64).unsafe_as(UInt64)
              payload = value.to_s(16).rjust(16, '0') if stream
              9
            when .string?
              raw = result.payload_for!(Token::String, String)
              value = raw.bytesize.to_u64
              payload = raw.to_slice.hexstring if stream
              10
            else
              raise "unexpected token #{token}"
            end
          else
            0
          end
    span = lexer.span
    puts "#{tag} #{span.begin} #{span.end} #{payload}" if stream
    digest = (((digest &* 31 &+ tag.to_u64) &* 31 &+ span.begin.to_u64) &* 31 &+ span.end.to_u64) &* 31 &+ value
  end
  digest
end

# ameba:enable Metrics/CyclomaticComplexity

if ARGV.first? == "--stream"
  consume(ARGV[1], true)
else
  source = File.read("examples/example.json")
  rounds = ENV.fetch("LOGOS_BENCH_ROUNDS", "1").to_i
  total = 0_u64
  if ARGV.first? == "--checksum"
    rounds.times { total &+= consume(source, false) }
  else
    rounds.times { total &+= Token.lexer(source).count { true }.to_u64 }
  end
  puts total
end
