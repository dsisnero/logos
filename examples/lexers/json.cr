require "../../src/logos"

Logos.define Token do
  error_type Nil
  skip_regex "[ \t\r\n\f]+", :Whitespace

  token "false", :Boolean do |_lex|
    Logos::Filter::Emit.new(false)
  end

  token "true", :Boolean do |_lex|
    Logos::Filter::Emit.new(true)
  end

  token "{", :BraceOpen
  token "}", :BraceClose
  token "[", :BracketOpen
  token "]", :BracketClose
  token ":", :Colon
  token ",", :Comma
  token "null", :Null

  regex "-?(?:0|[1-9]\\d*)(?:\\.\\d+)?(?:[eE][+-]?\\d+)?", :Number do |lex|
    Logos::Filter::Emit.new(lex.slice.to_f64)
  end

  regex %q("([^"\\\x00-\x1F]|\\(["\\bnfrt/]|u[a-fA-F0-9]{4}))*"), :String do |lex|
    Logos::Filter::Emit.new(lex.slice)
  end
end
