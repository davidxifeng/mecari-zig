#!/usr/bin/env bash
# Build on a host supported by upstream Mecari's Bazel toolchain.
set -euo pipefail
cd "$(dirname "$0")/.."
src=$(cd "$1" && pwd)
dest=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git -C "$src" archive 8c688b865ea15adec1c7d8a7454d5dee6aa8ea95 | tar -xf - -C "$tmp"
cp tools/reference.cc "$tmp/mecari/zig_reference.cc"
cat >> "$tmp/mecari/BUILD" <<'BUILD'

cc_binary(
    name = "zig_reference",
    srcs = ["zig_reference.cc"],
    deps = [
        ":input_normalization",
        ":japanese_analyzer_linear",
        ":japanese_analyzer_linear_pron_only",
        ":japanese_lattice_mecari",
        ":japanese_lattice_mecari_pron_only",
    ],
)
BUILD
cd "$tmp"
bazel build --config=opt //mecari:zig_reference
mkdir -p "$dest/.local"
cp bazel-bin/mecari/zig_reference "$dest/.local/ref"
