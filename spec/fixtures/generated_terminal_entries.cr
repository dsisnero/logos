checked = Logos.generated_matcher?("CheckedTerminals").not_nil!
resolved = Logos.generated_matcher?("ResolvedTerminals").not_nil!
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
          # Only the keyword "if" and the identifier can overlap here.
          raise "unexpected tie" unless ids.map(&.to_i).to_a.sort == [3, 4]
          expected = {width, Regex::Automata::PatternID.new(3)}
        end
      end
      actual = resolved.call(input, offset)
      raise "mismatch on #{bytes} at #{offset}: #{actual} / #{expected}" unless actual == expected
    end
  end
end
