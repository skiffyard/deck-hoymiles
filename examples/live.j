#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * One reading of live data, on a DTU with or without encryption. Run with:
 *   DTU_HOST=192.168.1.40 jennifer run examples/live.j
 */

use io;
use os;

import "../src/hoymiles.j" as hoymiles;

def host as string init os.getEnv("DTU_HOST");
if ($host == "") {
    io.eprintf("set DTU_HOST to the DTU's address first\n");
    exit 1;
}

try {
    # app info first: it says whether the DTU encrypts, and what its clock reads
    def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options($host));
    def now as hoymiles.RealData init hoymiles.realData($dtu);
    io.printf("%f|prec=1 W now, %d Wh today\n", $now.powerW, $now.dailyEnergyWh);
    for (def p in $now.ports) {
        io.printf(
            "  %s port %d: %f|prec=1 W, %f|prec=1 V, %f|prec=2 A\n",
            $p.serial,
            $p.port,
            $p.powerW,
            $p.voltageV,
            $p.currentA);
    }
    for (def inv in $now.inverters) {
        io.printf(
            "  %s: grid %f|prec=1 V, %f|prec=2 Hz, %f|prec=1 °C\n",
            $inv.serial,
            $inv.voltageV,
            $inv.frequencyHz,
            $inv.temperatureC);
    }
} catch (e) {
    if ($e.kind == "net") {
        # an HMS-W inverter switches its Wi-Fi off at night
        io.printf("the DTU is not reachable: %s\n", $e.message);
        exit 0;
    }
    throw $e;
}
