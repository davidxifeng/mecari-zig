#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p models
base=https://github.com/google/mecari/releases/download/models-20261212
while read -r sha name; do
    file=models/$name
    if [[ -f $file ]] && echo "$sha  $file" | shasum -a 256 -c -; then continue; fi
    tmp=$(mktemp "$file.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    curl -fLsS --retry 3 "$base/$name.xz" | xz -dc > "$tmp"
    echo "$sha  $tmp" | shasum -a 256 -c -
    mv "$tmp" "$file"
    trap - EXIT
done < tools/models.sha256
