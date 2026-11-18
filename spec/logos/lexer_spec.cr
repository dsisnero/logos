require "../spec_helper"

module Logos::Spec
  # Dummy token enum for testing Lexer
  enum DummyToken
    A
    B
    Error
  end

  # Define class method lex
  def DummyToken.lex(lexer : Logos::Lexer(self, ::String, NoExtras, Nil)) : Logos::Result(self, Nil)?
    nil
  end
end

describe Logos::Lexer do
  it "can be instantiated with a token type" do
    source = "test"
    lexer = Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil).new(source)
    lexer.should be_a(Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil))
  end

  it "borrows the remaining bytes from the current cursor through EOF" do
    source = "aλ"
    lexer = Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil).new(source)
    lexer.bump(1)
    lexer.remainder_bytes.should eq("λ".to_slice)
    lexer.remainder_bytes.to_unsafe.should eq(source.to_unsafe + 1)
    lexer.bump(2)
    lexer.remainder_bytes.should be_empty

    bytes = Bytes[0, 0xff]
    binary = Logos::Lexer(Logos::Spec::DummyToken, Bytes, Logos::NoExtras, Nil).new(bytes)
    binary.bump(1)
    binary.remainder_bytes.should eq(Bytes[0xff])
    binary.remainder_bytes.to_unsafe.should eq(bytes.to_unsafe + 1)
  end

  it "can iterate over tokens" do
    lexer = Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil).new("")
    lexer.next.should eq(Iterator::Stop::INSTANCE)
  end
end
