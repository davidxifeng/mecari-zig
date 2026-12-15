"""Rebuild compact Unicode tables. Run from the repo root next to mecari."""

import pathlib
import struct
import subprocess
import tempfile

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
    for (int cp=0; cp<=0x10ffff; ++cp)
        putchar(uscript_hasScript(cp, USCRIPT_LATIN) |
                (u_hasBinaryProperty(cp, UCHAR_CASE_SENSITIVE) << 1) |
                (u_hasBinaryProperty(cp, UCHAR_EMOJI) << 2) |
                (u_hasBinaryProperty(cp, UCHAR_VARIATION_SELECTOR) << 3) |
                (uscript_hasScript(cp, USCRIPT_KATAKANA) << 4) |
                (uscript_hasScript(cp, USCRIPT_HAN) << 5));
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
    for name, start in zip(("categories", "scripts", "types", "properties"), range(0, len(tables), 0x110000)):
        data = tables[start:start + 0x110000]
        blocks = {}
        offsets = bytearray()
        for i in range(0, len(data), 256):
            block = data[i : i + 256]
            offsets.extend(struct.pack("<H", blocks.setdefault(block, len(blocks))))
        (out / (name + ".bin")).write_bytes(offsets + b"".join(blocks))
