require "../spec_helper"
require "regex-automata"

module Logos::Spec::GeneratedMatcher
  Logos.register_generated_matcher(
    "OffsetToken",
    ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      if offset < input.size && input[offset] == 'a'.ord.to_u8
        {1, [::Regex::Automata::DFA::PatternID.new(0)]}
      end
    end
  )

  Logos.define LiveRegistrationToken do
    token "a", :A
    token "b", :B, payload: Int32 do |lex|
      lex.offset
    end
    skip_token " "
  end

  Logos.define ActionPathToken do
    token "+", :Plus
    skip_token " "
    skip_token "~" do |lex|
      lex.bump(1)
    end
    token "n", :Number, payload: Int32 do |lex|
      lex.offset
    end
  end

  Logos.define BinaryRestartToken do
    utf8 false
    skip_token " "
    token "a", :A
    token "b", :B
  end

  Logos.define OffsetToken do
    token "a", :A
  end

  Logos.register_generated_matcher(
    "GeneratedDefaultPriorityToken",
    ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      if offset < input.size
        {1, StaticArray[::Regex::Automata::PatternID.new(0), ::Regex::Automata::PatternID.new(1)]}
      end
    end,
    [2, 2],
  )

  Logos.define GeneratedDefaultPriorityToken do
    skip_regex ".", :Ignore, priority: 1
    regex "[0-9]+", :Number
  end

  Logos.register_generated_matcher(
    "GeneratedDuplicateVariantToken",
    ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      if offset < input.size
        {1, StaticArray[::Regex::Automata::PatternID.new(0), ::Regex::Automata::PatternID.new(1)]}
      end
    end,
    [2, 2],
  )

  Logos.define GeneratedDuplicateVariantToken do
    regex "a", :A
    regex "[a]", :A
  end

  Logos.register_generated_matcher(
    "InvalidUtf8OffsetToken",
    ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      if offset < input.size
        {1, [::Regex::Automata::DFA::PatternID.new(0)]}
      end
    end
  )

  Logos.define InvalidUtf8OffsetToken do
    regex ".", :Character
  end
end

describe "generated matchers" do
  it "observes late registration and replacement on the same lexer" do
    type = Logos::Spec::GeneratedMatcher::LiveRegistrationToken
    slot = Logos.generated_matcher_slot("LiveRegistrationToken")
    slot.registration.should be_nil
    lexer = type.lexer("a a a")
    lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
    lexer.span.should eq(0...1)

    matcher = ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      if offset < input.size
        if input[offset] == 32_u8
          {1, ::Regex::Automata::PatternID.new(2)}
        else
          {1, StaticArray[::Regex::Automata::PatternID.new(0), ::Regex::Automata::PatternID.new(1)]}
        end
      end
    end
    Logos.register_generated_matcher("LiveRegistrationToken", matcher, [1, 2, 2])
    first_registration = slot.registration.not_nil!
    second = lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil))
    type.b_value!(second).should eq(3)
    lexer.span.should eq(2...3)

    Logos.register_generated_matcher("LiveRegistrationToken", matcher, [2, 1, 2])
    slot.should be(Logos.generated_matcher_slot("LiveRegistrationToken"))
    slot.registration.should_not be(first_registration)
    lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
    lexer.span.should eq(4...5)
    lexer.next.should be_a(Iterator::Stop)
  end

  it "revalidates a replacement binding before calling the matcher and can resume after failure" do
    name = "LiveRegistrationToken"
    slot = Logos.generated_matcher_slot(name)
    prior = slot.registration
    rules = [{"pattern" => "a"}, {"pattern" => "b"}, {"pattern" => " "}]
    subpatterns = [] of {String, String, Bool}
    valid = Logos::GeneratedBinding.new(true, rules, subpatterns)
    invalid = Logos::GeneratedBinding.new(true, rules.reverse, subpatterns)
    calls = [] of Int32
    matcher = ->(_input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      {1, Regex::Automata::PatternID.new(0)}
    end

    begin
      Logos.register_generated_matcher(name, matcher, binding: valid)
      lexer = Logos::Spec::GeneratedMatcher::LiveRegistrationToken.lexer("aa")
      lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
      lexer.span.should eq(0...1)
      Logos.register_generated_matcher(name, matcher, binding: invalid)
      2.times do
        error = expect_raises(Exception) { lexer.next }
        error.message.should eq("Generated matcher binding for LiveRegistrationToken differs at rule 0 pattern. Regenerate the matcher from matching rules.")
        lexer.span.should eq(1...1)
        calls.should eq([0])
      end
      Logos.register_generated_matcher(name, matcher, binding: valid)
      lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
      lexer.span.should eq(1...2)
      calls.should eq([0, 1])
    ensure
      slot.registration = prior
    end
  end

  it "retains a saved payload when replacing a single-winner matcher on a live lexer" do
    type = Logos::Spec::GeneratedMatcher::LiveRegistrationToken
    slot = Logos.generated_matcher_slot("LiveRegistrationToken")
    prior = slot.registration
    calls = [] of Int32
    initial = ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      case input[offset]?
      when 98 then {1, Regex::Automata::PatternID.new(1)}
      when 32 then {1, Regex::Automata::PatternID.new(2)}
      end
    end
    replacement = ->(_input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      {1, Regex::Automata::PatternID.new(0)}
    end
    begin
      Logos.register_generated_matcher("LiveRegistrationToken", initial)
      lexer = type.lexer(" b!")
      saved = lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil))
      lexer.span.should eq(1...2)
      Logos.register_generated_matcher("LiveRegistrationToken", replacement)
      lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
      lexer.span.should eq(2...3)
      type.b_value!(saved).should eq(2)
      calls.should eq([0, 1, 2])
    ensure
      slot.registration = prior
    end
  end

  it "calls a generated matcher once per offset across skips, callbacks and misses" do
    type = Logos::Spec::GeneratedMatcher::ActionPathToken
    slot = Logos.generated_matcher_slot("ActionPathToken")
    prior = slot.registration
    calls = [] of Int32
    matcher = ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      case input[offset]?
      when  43 then {1, Regex::Automata::PatternID.new(0)}
      when  32 then {1, Regex::Automata::PatternID.new(1)}
      when 126 then {1, Regex::Automata::PatternID.new(2)}
      when 110 then {1, Regex::Automata::PatternID.new(3)}
      when  63 then Logos::GeneratedMiss.new(1)
      end
    end
    begin
      Logos.register_generated_matcher("ActionPathToken", matcher)
      lexer = type.lexer("n  ~x+? ")
      stream = lexer.spanned.map do |result, span|
        if result.ok?
          {result.unwrap.to_s, result.payload_for(result.unwrap, Int32), span}
        else
          {"error", nil, span}
        end
      end.to_a
      stream.should eq([{"Number", 1, 0...1}, {"Plus", nil, 5...6}, {"error", nil, 6...7}])
      lexer.span.should eq(8...8)
      calls.should eq([0, 1, 2, 3, 5, 6, 7])
    ensure
      slot.registration = prior
    end
  end

  it "steps over one direct skip and observes a matcher replacement during iterator skips" do
    type = Logos::Spec::GeneratedMatcher::BinaryRestartToken
    slot = Logos.generated_matcher_slot("BinaryRestartToken")
    prior = slot.registration
    calls = [] of Int32
    replacement = ->(input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      case input[offset]?
      when 32 then {1, Regex::Automata::PatternID.new(0)}
      when 97 then {1, Regex::Automata::PatternID.new(2)}
      end
    end
    first = ->(_input : Bytes, offset : Int32) : Logos::GeneratedMatch do
      calls << offset
      Logos.register_generated_matcher("BinaryRestartToken", replacement) if offset == 1
      {1, Regex::Automata::PatternID.new(0)}
    end
    begin
      Logos.register_generated_matcher("BinaryRestartToken", first)
      lexer = type.lexer(Bytes[32, 32, 32, 97, 255, 32])
      type.lex(lexer).should be_nil
      lexer.span.should eq(0...1)
      stream = lexer.spanned.map { |result, span| {result.ok? ? result.unwrap.to_s : "error", span} }.to_a
      stream.should eq([{"B", 3...4}, {"error", 4...5}])
      calls.should eq([0, 1, 2, 3, 4, 5])
      lexer.span.should eq(6...6)
    ensure
      slot.registration = prior
    end
  end

  it "validates plain generated token and skip widths before changing the span" do
    type = Logos::Spec::GeneratedMatcher::ActionPathToken
    slot = Logos.generated_matcher_slot("ActionPathToken")
    prior = slot.registration
    begin
      {0, 1, 99}.each do |id|
        matcher = ->(_input : Bytes, _offset : Int32) : Logos::GeneratedMatch do
          {1, Regex::Automata::PatternID.new(id)}
        end
        Logos.register_generated_matcher("ActionPathToken", matcher)
        lexer = type.lexer("é")
        message = id == 99 ? "generated matcher returned an unknown pattern ID" : "Invalid Lexer bump"
        expect_raises(Exception, message) { lexer.next }
        lexer.span.should eq(0...0)
      end
    ensure
      slot.registration = prior
    end
  end

  it "rejects invalid replacement widths at a nonzero token start" do
    type = Logos::Spec::GeneratedMatcher::LiveRegistrationToken
    slot = Logos.generated_matcher_slot("LiveRegistrationToken")
    prior = slot.registration
    initial = ->(_input : Bytes, _offset : Int32) : Logos::GeneratedMatch { {1, Regex::Automata::PatternID.new(0)} }
    begin
      {-1, 1, 2, 3, 5, Int32::MAX}.each do |width|
        Logos.register_generated_matcher("LiveRegistrationToken", initial)
        lexer = type.lexer("a😀")
        lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::LiveRegistrationToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::LiveRegistrationToken::A)
        replacement = ->(_input : Bytes, _offset : Int32) : Logos::GeneratedMatch do
          {width, Regex::Automata::PatternID.new(0)}
        end
        Logos.register_generated_matcher("LiveRegistrationToken", replacement)
        expect_raises(Exception, "Invalid Lexer bump") { lexer.next }
        lexer.span.should eq(1...1)
      end
    ensure
      slot.registration = prior
    end
  end

  it "scans the original input at the current lexer offset" do
    lexer = Logos::Spec::GeneratedMatcher::OffsetToken.lexer("aa")

    lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::OffsetToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::OffsetToken::A)
    lexer.next.as(Logos::Result(Logos::Spec::GeneratedMatcher::OffsetToken, Nil)).unwrap.should eq(Logos::Spec::GeneratedMatcher::OffsetToken::A)
    lexer.next.should eq(Iterator::Stop::INSTANCE)
  end

  it "prefers the inferred generated priority over an explicitly weaker skip" do
    type = Logos::Spec::GeneratedMatcher::GeneratedDefaultPriorityToken
    results = type.lexer("7").spanned.to_a
    results.map { |result, span| {result.unwrap.to_s, span} }.should eq([{"Number", 0...1}])
  end

  it "rejects tied generated rules for the same variant" do
    lexer = Logos::Spec::GeneratedMatcher::GeneratedDuplicateVariantToken.lexer("a")
    expect_raises(Exception, /can match simultaneously/) { lexer.next }
  end

  it "keeps UTF-8 boundary validation for registered generated matchers" do
    lexer = Logos::Spec::GeneratedMatcher::InvalidUtf8OffsetToken.lexer("é")

    expect_raises(Exception, "Invalid Lexer bump") { lexer.next }
  end
end
