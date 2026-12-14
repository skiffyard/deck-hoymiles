#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0
# pragma-jennifer-capability: net

/**
 * Record a real DTU, for the hardware check: every frame as it went and came,
 * and what the deck makes of it. Read-only: app info, a heartbeat, live data,
 * performance mode (which only makes the DTU refresh faster), live data again.
 *
 *   DTU_HOST=192.168.1.40 jennifer run tools/record.j
 *
 * Environment:
 *   DTU_HOST       the DTU's address (required)
 *   DTU_PORT       its port (10081)
 *   RECORD_OUT     where the JSON goes
 *                  (~/.cache/hoymiles-plan/recordings/record-<time>.json)
 *   RECORD_PROBES  1 to also try what the protocol leaves open: a sequence
 *                  number far from the last, two requests 300 ms apart, and
 *                  a request whose time is an hour off
 *
 * Run it in daylight: an HMS-W inverter's Wi-Fi is off at night. Have the
 * vendor's app open at the same time, to hold its values against the raw
 * integers this prints.
 *
 * The JSON holds the DTU's enc_rand (its key) and its serial numbers. It is
 * written under ~/.cache and must never be committed; fixtures made from it
 * are re-encrypted under the test key first.
 */

use convert;
use fs;
use io;
use os;
use path;
use strings;
use time;

import "./record/recorder.j" as recorder;

def host as string init strings.trim(os.getEnv("DTU_HOST"));
if ($host == "") {
    io.eprintf("set DTU_HOST to the DTU's address first\n");
    exit 2;
}
def port as int init 10081;
if (os.getEnv("DTU_PORT") != "") {
    $port = convert.toInt(os.getEnv("DTU_PORT"));
}
def out as string init os.getEnv("RECORD_OUT");
if ($out == "") {
    $out = path.join(
        os.getEnv("HOME"),
        ".cache",
        "hoymiles-plan",
        "recordings",
        "record-" + time.format(time.now(), "%Y%m%d-%H%M%S") + ".json");
}
def probes as bool init os.getEnv("RECORD_PROBES") == "1";

def s as recorder.Session init recorder.session($host, $port, 10000);
io.printf("recording %s:%d ...\n", $host, $port);
$s = recorder.recordAppInfo($s);
$s = recorder.recordHeartbeat($s);
$s = recorder.recordRealData($s, "realData", 0, 0);
$s = recorder.recordPerformanceMode($s);
$s = recorder.recordRealData($s, "realData after performance mode", 0, 0);
if ($probes) {
    $s = recorder.recordRealData($s, "realData at sequence 40000", 40000, 0);
    $s = recorder.recordShortGap($s, 300);
    $s = recorder.recordRealData($s, "realData an hour ahead", 0, 3600);
}

fs.mkdirAll(path.dir($out));
fs.writeString($out, recorder.report($s));

io.printf("\n");
for (def line in recorder.findings($s)) {
    io.printf("%s\n", $line);
}
io.printf("\nraw fields and decoded values:\n");
for (def x in $s.exchanges) {
    if ($x.decoded != "") {
        io.printf("%s:\n  %s\n", $x.step, strings.replace($x.decoded, "\n", "\n  "));
    }
}
io.printf("\nwritten to %s (holds the DTU's key: keep it private)\n", $out);
