require "../spec_helper"

module Logos::Spec::ErrorRecovery
  # Fail if an internal error path requests the public, owned String suffix.
  class BorrowedLexer(T, S, E) < Logos::Lexer(T, S, Logos::NoExtras, E)
    def remainder : S
      raise "materialized the remaining input during error recovery"
    end
  end

  Logos.define Prefix do
    token "!", :Mark
    token "aéx", :Word
    error_type String do |lex|
      lex.slice
    end
  end

  Logos.define Binary do
    utf8 false
    token "!", :Mark
    error :Invalid
  end

  @[Logos::Token(:Mark, "!")]
  @[Logos::ErrorToken(:Invalid)]
  enum Explicit
    Mark
    Invalid
  end
  logos_derive(Explicit)

  describe "error recovery from borrowed bytes" do
    it "rounds partial prefixes on the original source before invoking the error callback" do
      lexer = BorrowedLexer(Prefix, String, String).new("!aêaé", Logos::NoExtras.new)
      lexer.next.should eq(Logos::Result(Prefix, String).ok(Prefix::Mark))
      lexer.next.should eq(Logos::Result(Prefix, String).error("aê"))
      lexer.span.should eq(1...4)
      lexer.next.should eq(Logos::Result(Prefix, String).error("aé"))
      lexer.span.should eq(4...7)
      lexer.next.should eq(Iterator::Stop::INSTANCE)
    end

    it "consumes individual invalid bytes for an explicit binary error token" do
      lexer = Binary.lexer(Bytes[33, 0xff, 0x80])
      lexer.next.should eq(Logos::Result(Binary, Nil).ok(Binary::Mark))
      [1...2, 2...3].each do |span|
        lexer.next.should eq(Logos::Result(Binary, Nil).ok(Binary::Invalid))
        lexer.span.should eq(span)
      end
      lexer.next.should eq(Iterator::Stop::INSTANCE)
    end

    it "emits one explicit error token per code point at a nonzero byte offset" do
      lexer = BorrowedLexer(Explicit, String, Nil).new("!λ😃", Logos::NoExtras.new)
      lexer.next.should eq(Logos::Result(Explicit, Nil).ok(Explicit::Mark))
      [1...3, 3...7].each do |span|
        lexer.next.should eq(Logos::Result(Explicit, Nil).ok(Explicit::Invalid))
        lexer.span.should eq(span)
      end
      lexer.next.should eq(Iterator::Stop::INSTANCE)
    end
  end
end
