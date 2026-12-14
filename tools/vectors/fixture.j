#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * Write the golden vectors into the test overlays' fixture file.
 *
 * Overlays run from a copy of `src/` alone (at `jvc publish` too), so
 * `tools/vectors/vectors.json` cannot be read there: this turns it into
 * `src/topics/fixtures/vectors_test.j`, the JSON as raw string pieces short
 * enough for a source line. Run from the repository root after
 * `tools/vectors/gen.py` has written a new `vectors.json`:
 *
 *   jennifer run tools/vectors/fixture.j
 * @module fixture
 * @license LGPL-3.0-only
 */
use fs;
use io;
use json;
use strings;

def const SOURCE as string init "tools/vectors/vectors.json";
def const TARGET as string init "src/topics/fixtures/vectors_test.j";
def const PIECE as int init 84;

def text as string init json.encode(json.decode(fs.readString(SOURCE)));
if (strings.contains($text, "'")) {
    io.eprintf("fixture: %s holds a single quote, which a raw string cannot\n", SOURCE);
    exit 1;
}

def lines as list of string init [
    "# SPDX-License-Identifier: LGPL-3.0-only",
    "# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>",
    "# pragma-jennifer-version: >=0.30.0",
    "",
    "# The golden test vectors from hoymiles-wifi 0.7.4, made by tools/vectors/gen.py",
    "# and written here by tools/vectors/fixture.j. Do not edit by hand.",
    "",
    "/** `tools/vectors/vectors.json`, in pieces short enough for a source line. */",
    "def const VECTOR_PARTS as list of string init ["
];
def at as int init 0;
while ($at < len($text)) {
    def end as int init $at + PIECE;
    if ($end > len($text)) {
        $end = len($text);
    }
    def sep as string init ",";
    if ($end == len($text)) {
        $sep = "";
    }
    $lines[] = "    '" + $text[$at..$end] + "'" + $sep;
    $at = $end;
}
$lines[] = "];";
$lines[] = "";
$lines[] = "/**";
$lines[] = " * The golden test vectors.";
$lines[] = " *";
$lines[] = ' * @return {json.Value} `tools/vectors/vectors.json`';
$lines[] = " */";
$lines[] = 'func vectors() as json.Value {';
$lines[] = '    return json.decode(strings.join(VECTOR_PARTS, ""));';
$lines[] = '}';
fs.writeString(TARGET, strings.join($lines, "\n") + "\n");
io.printf("wrote %s: %d pieces\n", TARGET, len($lines) - 18);
