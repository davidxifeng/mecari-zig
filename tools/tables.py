"""Rebuild compact Unicode tables. Run from the repo root next to mecari."""

import pathlib
import struct
import subprocess
import tempfile
import unicodedata as ud

out = pathlib.Path("src/data")
out.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory() as d:
    exe = d + "/categories"
    source = """
#include "mecari/char_category/char_category_internal.h"
#include <cstdio>
int main() {
    for (int cp=0; cp<=0x10ffff; ++cp)
        putchar('A' + mecari::char_category_internal::ComputeCharacterCategoryWithIcu(cp));
}
"""
    flags = subprocess.check_output(
        ["pkg-config", "--cflags", "--libs", "icu-uc"], text=True
    ).split()
    subprocess.run(
        [
            "c++",
            "-std=c++20",
            "-I../mecari",
            "../mecari/mecari/char_category/char_category_internal.cc",
            "-x",
            "c++",
            "-",
            "-o",
            exe,
            *flags,
        ],
        input=source,
        text=True,
        check=True,
    )
    cats = subprocess.check_output([exe])
    blocks = {}
    offsets = bytearray()
    for i in range(0, len(cats), 256):
        block = cats[i : i + 256]
        offsets.extend(struct.pack("<H", blocks.setdefault(block, len(blocks))))
    (out / "categories.bin").write_bytes(offsets + b"".join(blocks))


def compatibility(c, braille):
    i = ord(c)
    if braille:
        if any(
            l <= i <= h
            for l, h in [
                (0x2460, 0x2473),
                (0x24B6, 0x24FF),
                (0x1F10B, 0x1F10C),
                (0x1F12B, 0x1F12F),
                (0x1F150, 0x1F169),
            ]
        ):
            return False
        if ud.category(c)[0] == "N" and c not in "²³¹" and not 0x2070 <= i <= 0x209F:
            return True
    return (
        c in "ゟℯ"
        or (0x2100 <= i <= 0x214F and c != "ℳ" and ud.category(c)[0] == "L")
        or any(
            l <= i <= h
            for l, h in [
                (0x1D400, 0x1D7FF),
                (0xFF00, 0xFFEF),
                (0x3300, 0x33FF),
                (0x2460, 0x24FF),
                (0x1F100, 0x1F1FF),
                (0x3200, 0x32FF),
                (0xFB00, 0xFB4F),
            ]
        )
    )


special = dict(
    zip(
        "㍸㍹㎟㎠㎡㎢㎣㎤㎥㎦㎨㎯",
        "dm² dm³ mm² cm² m² km² mm³ cm³ m³ km³ m/s² rad/s²".split(),
    )
)
special.update(dict.fromkeys("´‘’‚‛", "'"))
special.update(dict.fromkeys("‐‑‒–—―−⸺⸻﹣－", "-"))
special.update(
    dict.fromkeys(
        "\u200e\u200f\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069\xad\u2060",
        "",
    )
)
special["﨑"] = "崎"
records = bytearray()
pool = bytearray()
pairs = []
for i in range(0x110000):
    c = chr(i)
    if ud.category(c) in ("Cs", "Cn"):
        continue
    parts = ud.decomposition(c).split()
    if len(parts) == 2 and not parts[0].startswith("<"):
        l, r = (int(x, 16) for x in parts)
        if ud.normalize("NFC", chr(l) + chr(r)) == c:
            pairs.append((l, r, i))
    variants = []
    for braille in [False, True]:
        s = ud.normalize("NFKC" if compatibility(c, braille) else "NFC", c)
        variants.append(special.get(c, "".join(special.get(ch, ch) for ch in s)))
    if variants != [c, c]:
        a, b = (v.encode() for v in variants)
        records.extend(struct.pack("<IHBB", i, len(pool), len(a), len(b)))
        pool.extend(a + b)
(out / "norm.bin").write_bytes(records)
(out / "pool.bin").write_bytes(pool)
(out / "pairs.bin").write_bytes(
    b"".join(struct.pack("<III", *row) for row in sorted(pairs))
)
