#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * What a DTU says about itself: serials, versions, whether it encrypts, and
 * how far its clock is from this host's. Run with:
 *   DTU_HOST=192.168.1.40 jennifer run examples/info.j
 */

use io;
use os;
use time;

import "../src/hoymiles.j" as hoymiles;

def host as string init os.getEnv("DTU_HOST");
if ($host == "") {
    io.eprintf("set DTU_HOST to the DTU's address first\n");
    exit 1;
}

def dtu as hoymiles.Dtu init hoymiles.open(hoymiles.options($host));
def info as hoymiles.AppInfo init hoymiles.appInfo($dtu);
io.printf(
    "DTU %s, firmware %d, hardware %d\n",
    $info.dtuSerial,
    $info.dtuSwVersion,
    $info.dtuHwVersion);
io.printf("encrypted: %t\n", $info.encrypted);
io.printf("its clock is %d s from this host's\n", $info.timestamp - time.unix(time.now()));
for (def inv in $info.inverters) {
    io.printf("inverter %s, firmware %d\n", $inv.serial, $inv.swVersion);
}
