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

  it "checks signed bumps before committing the byte span" do
    source = "aé€😀"
    text = Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil).new(source)
    binary = Logos::Lexer(Logos::Spec::DummyToken, Bytes, Logos::NoExtras, Nil).new(source.to_slice)
    boundaries = [0, 1, 3, 6, 10]

    (0..source.bytesize).each do |offset|
      if boundaries.includes?(offset)
        text.bump(offset)
        text.span.should eq(0...offset)
        text.bump(-offset)
      else
        expect_raises(Exception, "Invalid Lexer bump") { text.bump(offset) }
      end
      text.span.should eq(0...0)
      binary.bump(offset)
      binary.span.should eq(0...offset)
      binary.bump(-offset)
    end

    {text, binary}.each do |lexer|
      lexer.bump(source.bytesize)
      {1, Int32::MAX, Int32::MIN}.each do |width|
        expect_raises(Exception, "Invalid Lexer bump") { lexer.bump(width) }
        lexer.span.should eq(0...source.bytesize)
      end
    end
  end

  it "can iterate over tokens" do
    lexer = Logos::Lexer(Logos::Spec::DummyToken, String, Logos::NoExtras, Nil).new("")
    lexer.next.should eq(Iterator::Stop::INSTANCE)
  end
end
