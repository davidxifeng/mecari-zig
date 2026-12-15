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
#include <unicode/uscript.h>
#include <unicode/uchar.h>
int main() {
    for (int cp=0; cp<=0x10ffff; ++cp)
        putchar('A' + mecari::char_category_internal::ComputeCharacterCategoryWithIcu(cp));
    for (int cp=0; cp<=0x10ffff; ++cp) {
        UErrorCode err = U_ZERO_ERROR;
        const int script = uscript_getScript(cp, &err);
        if (script < 0 || script >= 256 || U_FAILURE(err)) return 1;
        putchar(script);
    }
    for (int cp=0; cp<=0x10ffff; ++cp)
        putchar(u_charType(cp));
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
    tables = subprocess.check_output([exe])
    for name, start in zip(("categories", "scripts", "types"), range(0, len(tables), 0x110000)):
        data = tables[start:start + 0x110000]
        blocks = {}
        offsets = bytearray()
        for i in range(0, len(data), 256):
            block = data[i : i + 256]
            offsets.extend(struct.pack("<H", blocks.setdefault(block, len(blocks))))
        (out / (name + ".bin")).write_bytes(offsets + b"".join(blocks))


def compatibility(c):
    i = ord(c)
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
    # The C++ text entry point applies the same normalization to all models.
    s = ud.normalize("NFKC" if compatibility(c) else "NFC", c)
    replacement = special.get(c, "".join(special.get(ch, ch) for ch in s))
    if replacement != c:
        encoded = replacement.encode()
        records.extend(struct.pack("<IHB", i, len(pool), len(encoded)))
        pool.extend(encoded)
(out / "norm.bin").write_bytes(records)
(out / "pool.bin").write_bytes(pool)
(out / "pairs.bin").write_bytes(
    b"".join(struct.pack("<III", *row) for row in sorted(pairs))
)
