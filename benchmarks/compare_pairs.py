"""Compare two release lexers with alternating command order."""

import argparse
import json
import os
from pathlib import Path
import resource
import statistics
import subprocess
import time

from benchmark_power import check_power


def measure(binary, rounds, flags, expected):
    env = dict(os.environ, LOGOS_BENCH_ROUNDS=str(rounds))
    power_before = check_power()
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    started = time.perf_counter()
    output = subprocess.check_output([binary.resolve(), *flags], env=env, text=True)
    elapsed = time.perf_counter() - started
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    power_after = check_power()
    if output.strip() != str(expected):
        raise RuntimeError(f"{binary} emitted {output.strip()} (expected {expected})")
    cpu = (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime)
    sample = {"wall": elapsed, "cpu": cpu}
    if power_before is not None:
        sample.update(power_before=power_before, power_after=power_after)
    return sample


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--rounds", type=int, default=6000)
    parser.add_argument("--pairs", type=int, default=16)
    parser.add_argument("--output", type=Path, help="save individual timings as JSON")
    parser.add_argument("--checksum", action="store_true", help="consume token identities and spans")
    parser.add_argument("--tokens-per-round", type=int, default=5000, help="expected count for the fixture")
    args = parser.parse_args()
    if args.tokens_per_round < 1:
        parser.error("expected token count must be positive")
    if args.rounds < 1 or args.pairs < 2 or args.pairs % 2:
        parser.error("use positive rounds and an even number of pairs")

    binaries = {"baseline": args.baseline, "candidate": args.candidate}
    flags = ["--checksum"] if args.checksum else []
    expected = args.tokens_per_round * args.rounds
    if args.checksum:
        env = dict(os.environ, LOGOS_BENCH_ROUNDS="1")
        reference = int(subprocess.check_output([args.baseline.resolve(), *flags], env=env))
        expected = (reference * args.rounds) % (1 << 64)
    for _ in range(2):
        for binary in binaries.values():
            measure(binary, args.rounds, flags, expected)

    pairs = []
    for index in range(args.pairs):
        order = binaries if index % 2 == 0 else reversed(binaries)
        pairs.append({name: measure(binaries[name], args.rounds, flags, expected) for name in order})

    if args.output:
        report = {
            "rounds": args.rounds,
            "tokens_per_round": args.tokens_per_round,
            "consumer": "checksum" if args.checksum else "count",
            "identifier_bytes": os.environ.get("LOGOS_BENCH_IDENTIFIER_BYTES"),
            "mixed_identifier_bytes": os.environ.get("LOGOS_BENCH_MIXED_IDENTIFIER_BYTES"),
            "pairs": pairs,
        }
        args.output.write_text(json.dumps(report, indent=2) + "\n")

    for metric in ("wall", "cpu"):
        for name in binaries:
            samples = [pair[name][metric] for pair in pairs]
            print(f"{metric} {name}: {statistics.mean(samples):.3f} s mean, "
                  f"{statistics.stdev(samples):.3f} s SD")
        ratios = [pair["candidate"][metric] / pair["baseline"][metric] for pair in pairs]
        wins = sum(ratio < 1 for ratio in ratios)
        print(f"{metric}: median candidate/baseline {statistics.median(ratios):.3f}, "
              f"candidate faster in {wins}/{args.pairs} pairs")


if __name__ == "__main__":
    main()
