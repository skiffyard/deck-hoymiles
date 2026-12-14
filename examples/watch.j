#!/usr/bin/env -S jennifer run
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

/**
 * Poll the total power every DTU_EVERY seconds (default 60), DTU_COUNT times
 * (default 5). Below 35 seconds it turns performance mode on first, so the
 * DTU refreshes its data that often. Run with:
 *   DTU_HOST=192.168.1.40 DTU_EVERY=30 jennifer run examples/watch.j
 */

use convert;
use io;
use os;
use time;

import "../src/hoymiles.j" as hoymiles;

/**
 * A whole number from the environment.
 *
 * @param name {string} the variable
 * @param fallback {int} its value when unset
 * @return {int} the number
 */
func envInt(name as string, fallback as int) as int {
    if (os.getEnv($name) == "") {
        return $fallback;
    }
    return convert.toInt(os.getEnv($name));
}

def host as string init os.getEnv("DTU_HOST");
if ($host == "") {
    io.eprintf("set DTU_HOST to the DTU's address first\n");
    exit 1;
}
def every as int init envInt("DTU_EVERY", 60);
def count as int init envInt("DTU_COUNT", 5);

def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options($host));
if ($every < 35) {
    hoymiles.enablePerformanceMode($dtu);
}
for (def i in 0..$count) {
    if ($i > 0) {
        time.sleep(time.fromMilliseconds($every * 1000));
    }
    def now as hoymiles.RealData init hoymiles.realData($dtu);
    io.printf("%s %f|prec=1 W\n", time.format(time.now(), "%H:%M:%S"), $now.powerW);
}
