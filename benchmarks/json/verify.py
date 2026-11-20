"""Verify the shipped JSON lexer stream before comparing release timings."""

import os
from pathlib import Path
import subprocess
import sys


def stream(binary, source):
    return subprocess.check_output([binary, "--stream", source], text=True)


def verify(crystal, rust):
    # (tag, start byte, exclusive end byte, payload). Strings are raw JSON lexemes.
    valid = ' [true,false,null,-1.25e2,"é"]'
    expected = """4 1 2 -
1 2 6 true
7 6 7 -
1 7 12 false
7 12 13 -
8 13 17 -
7 17 18 -
9 18 25 c05f400000000000
7 25 26 -
10 26 30 22c3a922
5 30 31 -
"""
    # Position a multibyte error immediately after a completed token.
    invalid = "trueé{}"
    for binary in (rust, crystal):
        if stream(binary, valid) != expected or stream(binary, invalid) != (
            "1 0 4 true\n0 4 6 -\n2 6 7 -\n3 7 8 -\n"
        ):
            raise ValueError(f"{binary}: JSON payload/span contract failed")

    sample = Path("examples/example.json").read_text()
    fixtures = [
        sample, "", "  ", "tru", "truex", "-2e+", '"a\\n"', '{"x":0}',
        '"unterminated', '"ends\\', '"é\\"x"', '"\\u00af"', "-0.5E-4",
    ]
    for source in fixtures:
        if stream(crystal, source) != stream(rust, source):
            raise ValueError(f"JSON streams differ for {source[:80]!r}")

    # Check the timed entry points as well as the diagnostic stream.
    tokens = len(stream(rust, sample).splitlines())
    for flags in ([], ["--checksum"]):
        once = int(subprocess.check_output(
            [rust, *flags], env=dict(os.environ, LOGOS_BENCH_ROUNDS="1")
        ))
        if not flags and once != tokens:
            raise ValueError("Rust count differs from the verified stream")
        expected = (once * 3) % (1 << 64)
        for binary in (crystal, rust):
            actual = int(subprocess.check_output(
                [binary, *flags], env=dict(os.environ, LOGOS_BENCH_ROUNDS="3")
            ))
            if actual != expected:
                raise ValueError(f"{binary}: wrong timed result for {flags}")
    print(f"JSON release contract passed ({len(sample.encode())} bytes, {tokens} tokens per round)")


if __name__ == "__main__":
    verify(*sys.argv[1:])
