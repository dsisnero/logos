require "../spec_helper"

module Logos::Spec::RuntimePrefix
  @[Logos::Token(:Literal, "x", priority: 4)]
  @[Logos::Regex(:Letter, "[xy]")]
  enum Annotated
    Literal
    Letter
  end
  logos_derive(Annotated)

  Logos.define Outer do
    token "x", :Literal, priority: 4 do |lexer|
      nested = Annotated.lexer("yx")
      raise "nested stream" unless nested.spanned.to_a.map { |result, span| {result.unwrap, span} } == [
                                     {Annotated::Letter, 0...1}, {Annotated::Literal, 1...2},
                                   ]
      Logos::Filter::Emit.new(lexer.slice)
    end
    regex "[xy]", :Letter
  end

  describe "runtime prefix verification" do
    it "leaves no retained verifier cache for a single terminal token" do
      lexer = Annotated.lexer("x")
      lexer.next.as(Logos::Result(Annotated, Nil)).unwrap.should eq(Annotated::Literal)
      lexer.@prefix_caches.should be_nil
      lexer.next.should eq(Iterator::Stop::INSTANCE)
    end

    it "reuses per-pattern scratch across matches and isolates cloned and morphed cursors" do
      lexer = Outer.lexer("xxxy")
      lexer.next.as(Logos::Result(Outer, Nil)).payload_for!(Outer::Literal, String).should eq("x")
      lexer.span.should eq(0...1)
      caches = lexer.@prefix_caches.not_nil!
      caches.size.should eq(2)
      first_caches = caches.dup

      copy = lexer.clone
      inner = lexer.morph(Annotated)
      copy.@prefix_caches.should be_nil
      inner.@prefix_caches.should be_nil
      copy.next.as(Logos::Result(Outer, Nil)).unwrap.should eq(Outer::Literal)
      inner.next.as(Logos::Result(Annotated, Nil)).unwrap.should eq(Annotated::Literal)
      copy.span.should eq(1...2)
      inner.span.should eq(1...2)
      lexer.span.should eq(0...1)
      copy.@prefix_caches.not_nil!.each { |vm, cache| cache.should_not be(first_caches[vm]) }
      inner.@prefix_caches.not_nil!.size.should eq(2)

      lexer.next.as(Logos::Result(Outer, Nil)).unwrap.should eq(Outer::Literal)
      first_caches.each { |vm, cache| lexer.@prefix_caches.not_nil![vm].should be(cache) }
      lexer.spanned.to_a.map { |result, span| {result.unwrap, span} }.should eq([
        {Outer::Literal, 2...3}, {Outer::Letter, 3...4},
      ])
    end
  end
end
