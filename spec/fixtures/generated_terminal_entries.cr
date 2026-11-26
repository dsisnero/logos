checked = Logos.generated_matcher?("CheckedTerminals").not_nil!
resolved = Logos.generated_matcher?("ResolvedTerminals").not_nil!
# A truncated multibyte literal must retain its live prefix, while an
# unmatched byte and a call at EOF both return nil through the general API.
partial = Bytes[0, 195]
raise "lost failed prefix at EOF" unless resolved.call(partial, 1) == Logos::GeneratedMiss.new(1)
raise "unexpected match at EOF" unless resolved.call(partial, 2).nil?
raise "unexpected unmatched byte" unless resolved.call(Bytes[0], 0).nil?
raise "lost binary token at EOF" unless resolved.call(Bytes[255], 0) == {1, Regex::Automata::PatternID.new(6)}
# Cover each distinguished byte, a generic identifier byte and an unmatched byte.
alphabet = [59_u8, 61_u8, 105_u8, 102_u8, 120_u8, 195_u8, 169_u8, 255_u8, 33_u8, 0_u8]
(0..4).each do |length|
  alphabet.each_repeated_permutation(length) do |bytes|
    input = Bytes.new(length) { |index| bytes[index] }
    (0..length).each do |offset|
      expected = checked.call(input, offset)
      if expected.is_a?(Tuple)
        width, ids = expected
        unless ids.is_a?(Regex::Automata::PatternID)
          winner = case ids.map(&.to_i).to_a.sort
                   when [3, 4] then 3 # if
                   when [4, 8] then 8 # iff has explicit priority 10
                   when [4, 9] then 4 # ix has explicit priority 1
                   else             raise "unexpected tie"
                   end
          expected = {width, Regex::Automata::PatternID.new(winner)}
        end
      end
      actual = resolved.call(input, offset)
      raise "mismatch on #{bytes} at #{offset}: #{actual} / #{expected}" unless actual == expected
    end
  end
end

{"i", "if", "iff", "ix"}.each do |prefix|
  256.times do |byte|
    input = ("!" + prefix + String.new(Bytes[byte.to_u8])).to_slice
    extends = (97..122).includes?(byte)
    token = case
            when prefix == "if" && byte == 102 then 8
            when prefix == "i" && byte == 102  then 3
            when extends                       then 4
            when prefix == "if"                then 3
            when prefix == "iff"               then 8
            else                                    4
            end
    width = prefix.bytesize + (extends ? 1 : 0)
    raise "wrong keyword boundary" unless resolved.call(input, 1) == {width, Regex::Automata::PatternID.new(token)}
  end
end

{"l", "le", "let", "lett"}.each do |prefix|
  at_eof = ("!" + prefix).to_slice
  expected_id = prefix == "let" ? 10 : 4
  raise "wrong winner at EOF" unless resolved.call(at_eof, 1) == {prefix.bytesize, Regex::Automata::PatternID.new(expected_id)}
  256.times do |byte|
    input = ("!" + prefix + String.new(Bytes[byte.to_u8])).to_slice
    extends = (97..122).includes?(byte)
    keyword = prefix == "le" && byte == 116 || prefix == "let" && !extends
    width = prefix.bytesize + (extends ? 1 : 0)
    expected = {width, Regex::Automata::PatternID.new(keyword ? 10 : 4)}
    raise "wrong identifier-run winner" unless resolved.call(input, 1) == expected
  end
end
