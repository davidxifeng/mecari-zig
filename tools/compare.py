"""Check complete UTF-8 output against native Mecari or recorded oracle output."""

import argparse
import difflib
import random
import re
import statistics
import subprocess
from pathlib import Path

MODELS = ("readings", "prons", "tenji", "readings_pitch", "prons_pitch")
CORPUS = [
    Path("test") / (name + ".txt")
    for name in ("sentences", "mixed", "foreign", "edges", "parity", "upstream", "behavior")
]


def generated():
    subjects = "私 彼 彼女 皆さん 先生 祖父 山田さん 子供たち 友人 お母さん".split()
    periods = "毎朝 昨日 来週 朝から 週末は 先月 帰りに 土曜日に しばらく 今度".split()
    verbs = "図書館で本を読みます。 学校へ行く。 映画を見に行きました。 駅まで歩いてきた。 新しい仕事を始めた。".split()
    for subject in subjects:
        for period in periods:
            for verb in verbs:
                yield f"{subject}は{period}{verb}".encode()
    numbers = [
        *range(13),
        14,
        17,
        20,
        24,
        27,
        30,
        100,
        300,
        600,
        800,
        1000,
        3000,
        10000,
        12345,
    ]
    for counter in "本個人時匹杯分円冊日月歳階羽回年":
        for n in numbers:
            yield f"{n}{counter}です。".encode()

    # Nonsense words exercise the constrained G2P fallback more frequently
    # than dictionary words. Keep a deterministic corpus for differential runs.
    rng = random.Random(615)
    for _ in range(400):
        letters = rng.choices("abcdefghijklmnopqrstuvwxyz", k=rng.randint(5, 11))
        yield "".join(letters).encode()

    periods = ("", ":00", " AM", " PM", " UTC", " UTC+9", " UTC-4:30", " GMT", " JST", " PST")
    for _ in range(75):
        clock = f"{rng.randint(0,32)}:{rng.randrange(60):02}"
        yield (clock + rng.choice(periods)).encode()
        sep = rng.choice("/-.")
        d, m, y = rng.randrange(1, 32), rng.randrange(1, 13), rng.randrange(1950, 2050)
        yield f"{d}{sep}{m}{sep}{y}".encode()
        symbol = rng.choice(("$", "¥", "€", "£", "USD ", "CHF "))
        amount = str(rng.randint(0, 999))
        suffix = rng.choice((".01", ".90", ".00", ".25", "M", " billion", "k", ".09"))
        yield (symbol + amount + suffix).encode()


def run(exe, model, data, repeat=0):
    command = [exe.resolve(), model]
    if repeat:
        command.append(str(repeat))
    result = subprocess.run(
        command, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    )
    if result.returncode:
        raise SystemExit(
            f"{exe} returned {result.returncode}\n{result.stderr.decode(errors='replace')}"
        )
    if not repeat:
        return result.stdout
    init = re.search(rb"(\d+) us model init", result.stderr)
    timing = re.search(
        rb"(\d+) tokens incl warmup, ([.0-9]+) us/sentence", result.stderr
    )
    if not init or not timing:
        raise SystemExit(
            f"Unexpected benchmark output from {exe}\n{result.stderr.decode()}"
        )
    return int(timing[1]), float(timing[2]), int(init[1]) / 1000


def benchmark(args, model, data, name, expected_tokens):
    pair = [args.reference, args.exe]
    runs = {exe: [] for exe in pair}
    for i in range(args.rounds):
        for exe in pair[:: (-1) ** i]:
            count, latency, init = run(exe, model, data, args.repeat)
            if count != expected_tokens * (args.repeat + 1):
                raise SystemExit(f"{name} {exe} benchmark token count mismatch")
            runs[exe].append((latency, init))
    (cpp, cpp_init), (zig, zig_init) = [
        map(statistics.median, zip(*runs[exe])) for exe in pair
    ]
    print(
        f"  C++ {cpp:.2f} µs  Zig {zig:.2f} µs  {cpp/zig:.2f}x  "
        f"Zig {1e6/zig:,.0f} sentences/s  init C++ {cpp_init:.2f} ms  Zig {zig_init:.2f} ms",
        flush=True,
    )
    return cpp / zig


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, default=Path("zig-out/bin/mecari"))
    parser.add_argument(
        "--reference", type=Path, help="native tools/reference.cc executable"
    )
    parser.add_argument("--models", type=Path, default=Path("models"))
    parser.add_argument("--model", choices=MODELS, action="append")
    parser.add_argument(
        "--repeat", type=int, default=0, help="timed corpus passes after warmup"
    )
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--min-speedup", type=float, default=0)
    parser.add_argument(
        "--extended",
        action="store_true",
        help="add 1,557 generated sentences, numbers and foreign words",
    )
    parser.add_argument(
        "--record", action="store_true", help="update fixtures from the C++ oracle"
    )
    parser.add_argument("inputs", nargs="*", type=Path)
    args = parser.parse_args()
    if (
        args.extended or args.record or args.inputs or args.repeat
    ) and not args.reference:
        parser.error("Recording, custom input and benchmarking require --reference")
    if args.rounds < 1 or args.repeat < 0 or (args.min_speedup and not args.repeat):
        parser.error("Invalid benchmark settings")
    if args.record and (args.extended or args.inputs):
        parser.error("Only the standard corpus can be recorded")
    lines = [
        line
        for path in args.inputs or CORPUS
        for line in path.read_bytes().splitlines()
    ]
    if args.extended:
        lines.extend(generated())
    if not lines:
        parser.error("Empty corpus")
    data = b"\n".join(lines) + b"\n"
    failed = False
    for name in args.model or MODELS:
        model = args.models / f"mecari_{name}.bin"
        golden = Path("test/golden") / f"{name}.tsv"
        expected = (
            run(args.reference, model, data) if args.reference else golden.read_bytes()
        )
        if expected.splitlines().count(b"EOS") != len(lines):
            raise SystemExit(f"{name} incorrect reference size")
        if args.record:
            golden.parent.mkdir(exist_ok=True)
            golden.write_bytes(expected)
        actual = run(args.exe, model, data)
        if expected != actual:
            failed = True
            lhs, rhs = (out.split(b"EOS\n") for out in (expected, actual))
            bad = [i for i in range(len(lines)) if lhs[i : i + 1] != rhs[i : i + 1]]
            print(f"{name} mismatches {len(bad)}/{len(lines)}")
            for i in bad[:5]:
                print(i + 1, lines[i].decode())
                if i < len(rhs):
                    print(
                        "".join(
                            difflib.unified_diff(
                                lhs[i].decode().splitlines(True),
                                rhs[i].decode().splitlines(True),
                                "C++",
                                "Zig",
                                n=0,
                            )
                        ),
                        end="",
                    )
            continue
        tokens = len(actual.splitlines()) - len(lines)
        print(f"{name} passed {len(lines)} sentences, {tokens} tokens", flush=True)
        if (
            args.repeat
            and benchmark(args, model, data, name, tokens) < args.min_speedup
        ):
            print(f"  below required {args.min_speedup}x speedup")
            failed = True
    raise SystemExit(int(failed))


if __name__ == "__main__":
    main()
