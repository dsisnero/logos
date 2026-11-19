require "../src/logos"

macro action_benchmark_lexer(name)
  Logos.define {{name}} do
    error_type String do |lex|
      lex.slice
    end
    skip_regex "[ ]+"
    skip_token "~" do |lex|
      lex.bump(1)
    end
    token "+", :Plus
    token "!", :Bang do
      Logos::FilterResult::Error.new("rejected")
    end
    token "?", :Question do
      false
    end
    regex "[0-9]+", :Number, payload: Int32 do |lex|
      lex.slice.to_i
    end
  end
end

action_benchmark_lexer(ActionBenchmarkToken)

{% if flag?(:action_benchmark) %}
  require "../temp/generated_action_benchmark_token"

  def action_stream(input)
    ActionBenchmarkToken.lexer(input).spanned.map do |result, span|
      if result.ok?
        {result.unwrap.to_s, result.payload_for(result.unwrap, Int32), span}
      else
        {result.unwrap_error, nil, span}
      end
    end.to_a
  end

  raise "missing generated matcher" unless ActionBenchmarkToken.precompiled_dfa?
  if ARGV.first? == "--contract"
    expected = [{"Number", 12, 0...2}, {"Plus", nil, 5...6}, {"Number", 34, 7...9},
                {"rejected", nil, 10...11}, {"?", nil, 12...13}, {"é", nil, 14...16}]
    actual = action_stream("12 ~x+ 34 ! ? é")
    raise "unexpected callback stream #{actual.inspect}" unless actual == expected
  else
    input = "12 ~x+ 34 " * 1000
    rounds = ENV.fetch("LOGOS_BENCH_ROUNDS", "1000").to_i
    sum = 0
    rounds.times do
      ActionBenchmarkToken.lexer(input).each do |result|
        case result.unwrap
        when .number? then sum += ActionBenchmarkToken.number_value!(result)
        when .plus?   then sum += 1
        end
      end
    end
    raise "unexpected token or payload total" unless sum == 47_000 * rounds
    puts sum
  end
{% end %}
