require "../spec_helper"
{% if flag?(:codegen_library) %}
  require "../../src/logos_codegen"
  require "file_utils"

  describe Logos::Codegen do
    it "resolves the highest priority independently of pattern order" do
      patterns = JSON.parse(%([{"resolved_priority":1},{"resolved_priority":3}])).as_a
      Logos::Codegen.resolve_accept([0, 1], patterns).should eq(1)
      Logos::Codegen.resolve_accept([1, 0], patterns).should eq(1)
      Logos::Codegen.resolve_accept([] of Int32, patterns).should be_nil
    end

    it "emits inferred literal and regexp priorities for generic matchers" do
      patterns = JSON.parse(%([{"kind":"token","pattern":"é"},{"kind":"regex","pattern":"é"}])).as_a
      source = Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "UnicodePriority")
      source.should end_with(", [4, 2] of Int32)")
    end

    it "groups subpattern alternatives while compiling the manifest" do
      patterns = JSON.parse(%([{"kind":"regex","pattern":"~(?&part)+"},{"kind":"token","pattern":"(?&part)"}])).as_a
      dfa = Logos::Codegen.compile_dfa(patterns, {"part" => "a|b"}, true)

      dfa.find_longest_match_at_start("~abba").should eq({5, [Regex::Automata::PatternID.new(0)]})
      dfa.find_longest_match_at_start("bbb").should be_nil
      dfa.find_longest_match_at_start("(?&part)").should eq({8, [Regex::Automata::PatternID.new(1)]})
    end

    it "compiles per-pattern Unicode, byte, and case options in binary manifests" do
      patterns = JSON.parse(<<-JSON).as_a
        [
          {"kind":"regex","pattern":"~(?&digit)(?&raw)"},
          {"kind":"regex","pattern":"(?-i:k)é","bytes":false,"ignore_case":true},
          {"kind":"token","pattern":[255, 97],"ignore_case":true}
        ]
        JSON
      subpatterns = JSON.parse(%({"digit":{"pattern":"\\\\d","bytes":false},"raw":{"pattern":".","bytes":true}})).as_h
      dfa = Logos::Codegen.compile_dfa(patterns, subpatterns, false)

      dfa.find_longest_match_at_start(String.new(Bytes[0x7E, 0xD9, 0xA1, 0xFF])).should eq({4, [Regex::Automata::PatternID.new(0)]})
      dfa.find_longest_match_at_start("kÉ").should eq({3, [Regex::Automata::PatternID.new(1)]})
      dfa.find_longest_match_at_start("Ké").should be_nil
      dfa.find_longest_match_at_start(String.new(Bytes[0xFF, 0x41])).should eq({2, [Regex::Automata::PatternID.new(2)]})
    end

    it "specializes resolved tables while matching the checked scanner for every byte" do
      patterns = JSON.parse(<<-'JSON').as_a
        [
          {"kind":"regex","pattern":"(?m)a$","variant":"LineEnd"},
          {"kind":"token","pattern":"\n","variant":"Newline"},
          {"kind":"token","pattern":"éx","variant":"Word"},
          {"kind":"regex","pattern":"p+","variant":"ShortRun"},
          {"kind":"regex","pattern":"p+q+r","variant":"LongRun"}
        ]
        JSON
      subpatterns = {} of String => String
      resolved = Logos::Codegen.emit_matcher(patterns, subpatterns, true, "ResolvedByteCheck", resolve_priorities: true)
      checked = Logos::Codegen.emit_matcher(patterns, subpatterns, true, "CheckedByteCheck")
      resolved.should contain("WINNERS.unsafe_fetch")
      checked.should_not contain("unsafe_fetch")

      binary = JSON.parse(<<-'JSON').as_a
        [{"kind":"regex","pattern":"[\\x80-\\xFF]+","variant":"HighBytes"}]
        JSON
      binary_resolved = Logos::Codegen.emit_matcher(binary, subpatterns, false, "ResolvedBinaryRun", resolve_priorities: true)
      binary_checked = Logos::Codegen.emit_matcher(binary, subpatterns, false, "CheckedBinaryRun")

      quoted = JSON.parse([{kind: "regex", pattern: %q("([^"\\]|\\.)*")}].to_json).as_a
      quoted_resolved = Logos::Codegen.emit_matcher(quoted, subpatterns, false, "ResolvedQuoted", resolve_priorities: true)
      quoted_checked = Logos::Codegen.emit_matcher(quoted, subpatterns, false, "CheckedQuoted")
      quoted_resolved.should contain("index = scan_run(input, index,")
      quoted_checked.should_not contain("scan_run(")

      anchored = JSON.parse(<<-'JSON').as_a
        [
          {"kind":"regex","pattern":"k+","variant":"OrdinaryK","priority":1},
          {"kind":"regex","pattern":"k+$","variant":"FinalK","priority":2}
        ]
        JSON
      binary_resolved.should contain("scan_run(")
      binary_checked.should_not contain("scan_run(")

      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("resolved-byte-check", ".cr", dir: directory)
      begin
        file.puts %q(require "../src/logos")
        file.puts resolved
        file.puts checked
        file.puts binary_resolved
        file.puts quoted_checked
        file.puts quoted_resolved
        file.puts binary_checked
        file.puts Logos::Codegen.emit_matcher(anchored, subpatterns, true, "AnchoredRun", resolve_priorities: true)
        file.puts <<-'CRYSTAL'
          resolved = Logos.generated_matcher?("ResolvedByteCheck") || raise "missing resolved matcher"
          checked = Logos.generated_matcher?("CheckedByteCheck") || raise "missing checked matcher"
          fast_string = Logos.generated_matcher?("ResolvedQuoted").not_nil!
          table_string = Logos.generated_matcher?("CheckedQuoted").not_nil!
          {0, 1, 2, 3, 4, 5, 8, 257}.each do |width|
            prefix = "!\"" + "a" * width
            {"", "\"", "\\", "é\"", "\\\"x\""}.each do |suffix|
              input = (prefix + suffix).to_slice
              raise "quoted boundary differs" unless fast_string.call(input, 1) == table_string.call(input, 1)
            end
            256.times do |byte|
              input = (prefix + String.new(Bytes[byte.to_u8]) + "\"").to_slice
              raise "quoted byte differs" unless fast_string.call(input, 1) == table_string.call(input, 1)
            end
          end
          # Keep bytes after the exit so that the scanner tests each lane
          # in its block loop. With a short input the scalar tail can hide a
          # skipped comparison. An interior q run must preserve the p winner.
          (0..17).each do |width|
            prefix = "!p" + "q" * width
            {"", "r", "!", String.new(Bytes[0xff])}.each do |ending|
              input = (prefix + ending).to_slice
              expected = ending == "r" && width > 0 ? {width + 2, Regex::Automata::PatternID.new(4)} : {1, Regex::Automata::PatternID.new(3)}
              raise "checked EOF or exit differs" unless checked.call(input, 1) == expected
              raise "resolved EOF or exit differs" unless resolved.call(input, 1) == expected
              next if ending.empty?
              padded = (prefix + ending + "q" * 16).to_slice
              raise "checked interior exit differs" unless checked.call(padded, 1) == expected
              raise "resolved interior exit differs" unless resolved.call(padded, 1) == expected
            end
          end
          prefix = "p" * 1_024
          short = {prefix.bytesize, Regex::Automata::PatternID.new(3)}
          long = {prefix.bytesize + 3, Regex::Automata::PatternID.new(4)}
          raise "lost earlier acceptance" unless resolved.call((prefix + "qq!").to_slice, 0) == short
          raise "lost earlier acceptance at EOF" unless resolved.call((prefix + "qq").to_slice, 0) == short
          raise "lost later acceptance at EOF" unless resolved.call((prefix + "qqr").to_slice, 0) == long
          raise "lost unmatched prefix" unless resolved.call("é".to_slice, 0) == Logos::GeneratedMiss.new(2)
          line_end = {1, Regex::Automata::PatternID.new(0)}
          raise "empty input accepted" unless resolved.call(Bytes.empty, 0).nil?
          raise "accepted at the EOF cursor" unless resolved.call("a".to_slice, 1).nil?
          raise "lost anchored match at EOF" unless resolved.call("!a".to_slice, 1) == line_end
          raise "treated final dead byte as EOF" unless resolved.call("!a!".to_slice, 1) == Logos::GeneratedMiss.new(1)
          raise "wrong partial UTF-8 span at offset" unless resolved.call("!é".to_slice, 1) == Logos::GeneratedMiss.new(2)
          # Exercise each lane of a four-byte repeating run, including when
          # the first byte that exits it is invalid UTF-8 or the final byte.
          (5..26).each do |size|
            run = "p" * size
            short_run = {run.bytesize, Regex::Automata::PatternID.new(3)}
            long_run = {run.bytesize + 6, Regex::Automata::PatternID.new(4)}
            {"", "!", "é", String.new(Bytes[0xff]), "qqqqq"}.each do |suffix|
              input = ("!" + run + suffix).to_slice
              raise "lost short run at nonzero offset" unless resolved.call(input, 1) == short_run
            end
            input = ("!" + run + "qqqqqr").to_slice
            raise "lost later acceptance after multiple repeating states" unless resolved.call(input, 1) == long_run
          end
          anchored = Logos.generated_matcher?("AnchoredRun") || raise "missing anchored matcher"
          {"", "!"}.each do |suffix|
            input = ("!" + "k" * 257 + suffix).to_slice
            expected_id = suffix.empty? ? 1 : 0
            expected = {257, Regex::Automata::PatternID.new(expected_id)}
            raise "lost EOI-dependent winner" unless anchored.call(input, 1) == expected
          end
          binary_resolved = Logos.generated_matcher?("ResolvedBinaryRun") || raise "missing resolved binary matcher"
          binary_checked = Logos.generated_matcher?("CheckedBinaryRun") || raise "missing checked binary matcher"
          {1, 2, 3, 4, 5, 6, 7, 8, 9, 17, 33, 255, 256, 257}.each do |width|
            bytes = Bytes.new(width + 2) { |i| i == 0 || i == width + 1 ? 0_u8 : (128 + i % 128).to_u8 }
            {bytes, bytes[0, width + 1]}.each do |source|
              expected = {width, Regex::Automata::PatternID.new(0)}
              raise "incorrect binary run" unless binary_resolved.call(source, 1) == expected
              raise "binary scanner differs" unless binary_resolved.call(source, 1) == binary_checked.call(source, 1)
            end
          end
          raise "empty binary run matched" unless binary_resolved.call(Bytes[0], 0).nil?
          256.times do |byte|
            input = Bytes[0, 0xff, 0x80, byte.to_u8, 0x81]
            raise "binary exit differs" unless binary_resolved.call(input, 1) == binary_checked.call(input, 1)

            ["a", "é", "a\n", "éx"].each do |prefix|
              input = (prefix + String.new(Bytes[byte.to_u8])).to_slice
              (0..input.size).each do |offset|
                expected = checked.call(input, offset)
                actual = resolved.call(input, offset)
                raise "match differs at byte #{byte}, offset #{offset}: #{actual.inspect} != #{expected.inspect}" unless actual == expected
              end
            end
          end
          CRYSTAL
        file.close
        error = IO::Memory.new
        status = Process.run("crystal", ["run", file.path], chdir: root, error: error)
        raise error.to_s unless status.success?
      ensure
        file.delete
      end
    end

    it "preserves overlapping and repeated byte classes across nine distinct runs" do
      patterns = JSON.parse((0...10).map do |id|
        member = ('a'.ord + id % 9).chr
        {kind: "regex", pattern: "#{('A'.ord + id).chr}[0#{member}]*"}
      end.to_json).as_a
      patterns << JSON.parse(%q({"kind":"regex","pattern":"~[0a]+!"}))
      subpatterns = {} of String => String
      checked = Logos::Codegen.emit_matcher(patterns, subpatterns, false, "CheckedManyRuns")
      resolved = Logos::Codegen.emit_matcher(patterns, subpatterns, false, "ResolvedManyRuns", resolve_priorities: true)
      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("many-runs", ".cr", dir: directory)
      begin
        file.puts %q(require "../src/logos")
        file.puts checked, resolved
        file.puts File.read(File.join(root, "spec/fixtures/generated_many_runs.cr"))
        file.close
        error = IO::Memory.new
        status = Process.run("crystal", ["run", file.path], chdir: root, error: error)
        raise error.to_s unless status.success?
      ensure
        file.close
        file.delete
      end
    end

    it "returns proven one-byte terminals and preserves extendible prefixes" do
      patterns = JSON.parse(<<-'JSON').as_a
        [
          {"kind":"token","pattern":";"},
          {"kind":"token","pattern":"="},
          {"kind":"token","pattern":"=="},
          {"kind":"token","pattern":"if"},
          {"kind":"regex","pattern":"[a-z]+"},
          {"kind":"token","pattern":[195,169]},
          {"kind":"token","pattern":[255]},
          {"kind":"regex","pattern":"!$"},
          {"kind":"token","pattern":"iff","priority":10},
          {"kind":"token","pattern":"ix","priority":1},
          {"kind":"token","pattern":"let"}
        ]
        JSON
      subpatterns = {} of String => String
      checked = Logos::Codegen.emit_matcher(patterns, subpatterns, false, "CheckedTerminals")
      resolved = Logos::Codegen.emit_matcher(patterns, subpatterns, false, "ResolvedTerminals", resolve_priorities: true)
      resolved.should contain("return {1, ::Regex::Automata::PatternID.new(0)}")
      resolved.should_not contain("return {1, ::Regex::Automata::PatternID.new(1)}")
      resolved.should contain("finish - start_index == 3")
      resolved.should_not contain("return {2, ::Regex::Automata::PatternID.new(3)}") # iff can still win
      resolved.should_not contain("return {2, ::Regex::Automata::PatternID.new(9)}")
      checked.should_not contain("return {1, ::Regex::Automata::PatternID")

      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("terminal-entries", ".cr", dir: directory)
      begin
        file.puts %q(require "../src/logos")
        file.puts checked
        file.puts resolved
        file.puts File.read(File.join(root, "spec/fixtures/generated_terminal_entries.cr"))
        file.close
        error = IO::Memory.new
        status = Process.run("crystal", ["run", file.path], chdir: root, error: error)
        raise error.to_s unless status.success?
      ensure
        file.delete
      end
    end

    it "preserves matching boundaries and priorities in emitted matchers" do
      text = JSON.parse(%([{"kind":"token","pattern":"!"},{"kind":"token","pattern":"aéx"},{"kind":"token","pattern":"abc"}])).as_a
      bytes = JSON.parse(%([{"kind":"token","pattern":"!","resolved_priority":2},{"kind":"token","pattern":"abc","resolved_priority":6}])).as_a
      text_end = JSON.parse(%([{"kind":"token","pattern":"b"},{"kind":"regex","pattern":"a$"}])).as_a
      line_end = JSON.parse(%([{"kind":"token","pattern":"\\n","resolved_priority":2},{"kind":"regex","pattern":"(?m)a$","resolved_priority":2}])).as_a
      legacy = JSON.parse(%([{"kind":"regex","pattern":"a","resolved_priority":0},{"kind":"regex","pattern":"[a]","resolved_priority":0}])).as_a
      generic = JSON.parse(%([{"kind":"regex","pattern":".","variant":"Ignored","priority":1},{"kind":"regex","pattern":"a","variant":"A","priority":4}])).as_a
      shadowed = JSON.parse(%([{"kind":"regex","pattern":"a","variant":"Low","resolved_priority":2},{"kind":"regex","pattern":"[a]","variant":"Low","resolved_priority":2},{"kind":"regex","pattern":"[a-a]","variant":"High","resolved_priority":4}])).as_a
      deferred = JSON.parse(%([{"kind":"regex","pattern":"a","priority":2},{"kind":"regex","pattern":"[a]","priority":2}])).as_a
      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("matcher-prefix", ".cr", dir: directory)
      begin
        File.open(file.path, "w") do |io|
          io.puts %q(require "../src/logos")
          io.puts Logos::Codegen.emit_matcher(text, {} of String => String, true, "TextPrefixToken")
          io.puts Logos::Codegen.emit_matcher(bytes, {} of String => String, false, "BytePrefixToken")
          io.puts Logos::Codegen.emit_matcher(text_end, {} of String => String, true, "GeneratedTextEndToken")
          io.puts Logos::Codegen.emit_matcher(line_end, {} of String => String, true, "GeneratedLineEndToken")
          io.puts Logos::Codegen.emit_matcher(legacy, {} of String => String, true, "LegacyResolvedDuplicateToken")
          io.puts Logos::Codegen.emit_matcher(legacy, {} of String => String, true, "LegacyResolvedDistinctToken")
          io.puts Logos::Codegen.emit_matcher(generic, {} of String => String, true, "GenericManifestPriorityToken")
          io.puts Logos::Codegen.emit_matcher(shadowed, {} of String => String, true, "ResolvedShadowedToken")
          io.puts Logos::Codegen.emit_matcher(deferred, {} of String => String, true, "DeferredSkipTieToken")
          io << File.read(File.join(root, "spec/fixtures/generated_error_prefix.cr"))
          io << File.read(File.join(root, "spec/fixtures/generated_priorities.cr"))
        end
        error = IO::Memory.new
        status = Process.run("crystal", ["run", file.path], chdir: root, error: error)
        raise error.to_s unless status.success?
      ensure
        file.delete
      end
    end

    it "validates generated rule bindings and preserves matched callback payloads" do
      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("matcher-binding", ".cr", dir: directory)
      begin
        File.open(file.path, "w") do |io|
          io.puts %q(require "../src/logos")
          {
            "ByteArrayBoundToken"      => %([{"kind":"token","pattern":[255],"variant":"Mark"},{"kind":"regex","pattern":"~(?&digit)","variant":"Digit"}]),
            "ReorderedBindingToken"    => %([{"kind":"token","pattern":"a"},{"kind":"token","pattern":"b"}]),
            "KindBindingToken"         => %([{"kind":"regex","pattern":"a"}]),
            "SkipBindingToken"         => %([{"kind":"token","pattern":"a","skip":true}]),
            "EncodingBindingToken"     => %([{"kind":"token","pattern":"a"}]),
            "RuleEncodingBindingToken" => %([{"kind":"regex","pattern":".","bytes":true}]),
            "BoundResolvedToken"       => %([{"kind":"token","pattern":" ","skip":true,"resolved_priority":2},{"kind":"token","pattern":"+","variant":"Plus","resolved_priority":2},{"kind":"regex","pattern":"[0-9]+","variant":"Number","resolved_priority":2}]),
            "OptionsBindingToken"      => %([{"kind":"token","pattern":"a"}]),
            "VariantBindingToken"      => %([{"kind":"token","pattern":"a","variant":"A"}]),
            "SubpatternBindingToken"   => %([{"kind":"regex","pattern":"(?&digit)"}]),
            "BoundToken"               => %([{"kind":"token","pattern":" ","skip":true},{"kind":"token","pattern":"+","variant":"Plus"},{"kind":"regex","pattern":"[0-9]+","variant":"Number"}]),
          }.each do |name, json|
            subpatterns = case name
                          when "SubpatternBindingToken"
                            {"digit" => "[0-9]"}
                          when "ByteArrayBoundToken"
                            JSON.parse(%({"digit":{"pattern":"\\\\d","bytes":false}})).as_h
                          else
                            {} of String => String
                          end
            utf8 = !{"RuleEncodingBindingToken", "ByteArrayBoundToken"}.includes?(name)
            io.puts Logos::Codegen.emit_matcher(JSON.parse(json).as_a, subpatterns, utf8, name, validate_binding: true)
          end
          io << File.read(File.join(root, "spec/fixtures/generated_binding.cr"))
        end
        error = IO::Memory.new
        status = Process.run("crystal", ["run", file.path], chdir: root, error: error)
        raise error.to_s unless status.success?
      ensure
        file.delete
      end
    end

    it "binds anonymous skips without variants in a strict generated matcher" do
      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("anonymous-skip-matcher", ".cr", dir: directory)
      begin
        patterns = JSON.parse(<<-'JSON').as_a
          [
            {"kind":"regex","pattern":"[ ]+","skip":true,"variant":null},
            {"kind":"regex","pattern":"\n","skip":true,"variant":null},
            {"kind":"regex","pattern":"[a-z]","skip":false,"variant":"Word"}
          ]
          JSON
        file.puts %q(require "../src/logos")
        file.puts Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "AnonymousSkipToken", validate_binding: true)
        file.puts %q(require "../spec/logos/anonymous_skips_spec")
        file.close
        output = IO::Memory.new
        status = Process.run("crystal",
          ["spec", "-Danonymous_skip_prebuilt", file.path, "-e", "runs skip callbacks"],
          chdir: root, output: output, error: output)
        raise output.to_s unless status.success?
        output.to_s.should contain("1 examples, 0 failures, 0 errors")
      ensure
        file.delete
      end
    end

    it "attaches typed payloads in a strict generated matcher" do
      root = File.expand_path("../..", __DIR__)
      directory = File.join(root, "temp")
      FileUtils.mkdir_p(directory)
      file = File.tempfile("typed-payload-matcher", ".cr", dir: directory)
      begin
        patterns = JSON.parse(<<-'JSON').as_a
          [
            {"kind":"token","pattern":" ","skip":true,"variant":null},
            {"kind":"token","pattern":"let","skip":false,"variant":"Let"},
            {"kind":"token","pattern":"f","skip":false,"variant":"Flag"},
            {"kind":"token","pattern":"n","skip":false,"variant":"Nothing"},
            {"kind":"regex","pattern":"[0-9]+","skip":false,"variant":"Integer"},
            {"kind":"regex","pattern":"0x[0-9a-f]+","skip":false,"variant":"Integer"}
          ]
          JSON
        file.puts %q(require "../src/logos")
        file.puts Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "Token", validate_binding: true)
        file.puts %q(require "../spec/logos/typed_payload_spec")
        file.close
        output = IO::Memory.new
        status = Process.run("crystal",
          ["spec", "-Dtyped_payload_prebuilt", file.path, "-e", "reads saved DSL results"],
          chdir: root, output: output, error: output)
        raise output.to_s unless status.success?
        output.to_s.should contain("1 examples, 0 failures, 0 errors")
      ensure
        file.delete
      end
    end

    it "rejects greedy dot and empty subpattern rules unless allowed by the runtime contract" do
      subpatterns = {"optional" => "a?"}
      greedy = JSON.parse(%([{"kind":"regex","pattern":".+"}])).as_a
      allowed = JSON.parse(%([{"kind":"regex","pattern":".+","allow_greedy":true}])).as_a
      empty = JSON.parse(%([{"kind":"regex","pattern":"(?&optional)"}])).as_a

      expect_raises(Exception, /unbounded greedy dot/) { Logos::Codegen.emit_matcher(greedy, subpatterns, true, "Greedy") }
      expect_raises(Exception, /can match the empty string/) { Logos::Codegen.emit_matcher(empty, subpatterns, true, "Empty") }
      Logos::Codegen.emit_matcher(allowed, subpatterns, true, "Allowed").should contain("Generated_Allowed")
    end

    it "rejects zero-width rules and context-dependent starts in manifests" do
      subpatterns = {} of String => String
      [{"regex", "a?"}, {"token", ""}].each do |kind, pattern|
        patterns = JSON.parse([{kind: kind, pattern: pattern}].to_json).as_a
        expect_raises(Exception, /can match the empty string/) { Logos::Codegen.compile_dfa(patterns, subpatterns, true) }
      end
      patterns = JSON.parse(%([{"kind":"regex","pattern":"^a"}])).as_a
      expect_raises(Exception, /missing a universal start state/) { Logos::Codegen.compile_dfa(patterns, subpatterns, true) }
    end

    it "rejects duplicate variants before emission in either manifest form" do
      [nil, 2].each do |resolved|
        patterns = JSON.parse([
          {kind: "regex", pattern: "a", variant: "A", resolved_priority: resolved},
          {kind: "regex", pattern: "[a]", variant: "A", resolved_priority: resolved},
        ].to_json).as_a
        expect_raises(Exception, /can match simultaneously.*priority 2/) do
          Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "Duplicate")
        end
      end
    end

    it "rejects explicit skip ties and accepts them when shadowed in generic manifests" do
      patterns = JSON.parse(%([
        {"kind":"regex","pattern":"a","variant":"Ignored","priority":2},
        {"kind":"regex","pattern":"[a]","variant":"A","priority":2}
      ])).as_a
      expect_raises(Exception, /can match simultaneously.*priority 2/) do
        Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "SkipTie")
      end
      patterns << JSON.parse(%({"kind":"regex","pattern":"a","variant":"Top","priority":3}))
      Logos::Codegen.emit_matcher(patterns, {} of String => String, true, "Shadowed").should contain("Generated_Shadowed")
    end

    it "preserves first-match ties and rejects explicit ambiguity" do
      patterns = JSON.parse(%([{"resolved_priority":3},{"resolved_priority":3}])).as_a
      Logos::Codegen.resolve_accept([1, 0], patterns).should eq(1)
      patterns = JSON.parse(%([{"resolved_priority":3,"priority_explicit":true},{"resolved_priority":3,"priority_explicit":true}])).as_a
      expect_raises(Exception, /can match simultaneously/) { Logos::Codegen.resolve_accept([0, 1], patterns) }
    end
  end
{% end %}
