checked = Logos.generated_matcher?("CheckedManyRuns").not_nil!
resolved = Logos.generated_matcher?("ResolvedManyRuns").not_nil!
raise "empty input matched" unless resolved.call(Bytes.empty, 0).nil?
10.times do |id|
  lead = ('A'.ord + id).to_u8
  member = ('a'.ord + id % 9).to_u8
  (0..17).each do |width|
    input = Bytes.new(width + 3, member)
    input[0] = 255
    input[1] = lead
    256.times do |byte|
      input[-1] = byte.to_u8
      length = width + 1
      length += 1 if byte == member || byte == '0'.ord
      expected = {length, Regex::Automata::PatternID.new(id)}
      if length == width + 1
        padded = Bytes.new(input.size + 16, member)
        padded[0, input.size].copy_from(input)
        raise "checked block exit differed" unless checked.call(padded, 1) == expected
        raise "resolved block exit differed" unless resolved.call(padded, 1) == expected
      end
      raise "checked match differed" unless checked.call(input, 1) == expected
      raise "resolved match differed" unless resolved.call(input, 1) == expected
    end
  end
end

# The interior run keeps a live prefix until the final literal is consumed.
{1, 3, 4, 5, 7, 8, 9}.each do |width|
  prefix = "x~" + "0" * width
  {"", "?", "!"}.each do |ending|
    input = (prefix + ending).to_slice
    expected = ending == "!" ? {width + 2, Regex::Automata::PatternID.new(10)} : Logos::GeneratedMiss.new(width + 1)
    raise "checked prefix differed" unless checked.call(input, 1) == expected
    raise "resolved prefix differed" unless resolved.call(input, 1) == expected
  end
end
