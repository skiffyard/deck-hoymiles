<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Live data

`realData` asks for the DTU's current reading. A DTU with many inverters
sends it in several packages; the deck asks for each and merges them, so the
result is one `RealData` either way.

```jennifer
use io;
import "@skiffyard/hoymiles/" as hoymiles;

def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options("192.168.1.40"));
def now as hoymiles.RealData init hoymiles.realData($dtu);
io.printf("%f|prec=1 W, %d Wh today\n", $now.powerW, $now.dailyEnergyWh);
for (def p in $now.ports) {
    io.printf("%s port %d: %f|prec=1 W, %f|prec=1 V\n", $p.serial, $p.port, $p.powerW, $p.voltageV);
}
```

`examples/live.j` prints a whole reading, `examples/watch.j` polls one.

## What a reading holds

| Part | Holds |
|---|---|
| `RealData` | the DTU's serial number, when it took the reading, the power of every inverter together, their energy today |
| `ports` | one `PvPort` per PV input: its inverter's serial, the input's number from 1, voltage, current, power, energy today and in all |
| `inverters` | one `Inverter` per single-phase inverter: the grid side (voltage, frequency, active and reactive power, current, power factor), its temperature, warnings and power limit |

The lifetime energy of the whole system is the sum of `energyTotalWh` over the
ports.

## Units

The DTU sends integers; the deck scales them to their units.

| Value | Unit | DTU sends |
|---|---|---|
| power | W | tenths |
| voltage | V | tenths |
| current | A | hundredths |
| energy | Wh | Wh |
| grid frequency | Hz | hundredths |
| power factor | 0 to 1 | thousandths |
| temperature | °C | tenths |
| power limit | % of the rating | tenths |

The PV-input scales are the ones hoymetrics and the vendor's app use. The
inverter's grid-side scales are the usual Hoymiles ones; no source documents
them, so they are the first thing to check against the vendor's app.

## Serial numbers

A serial number is lowercase hexadecimal, as the vendor's app writes it:
`116100000001`. The first digits name the model.

## Performance mode

`enablePerformanceMode` asks the DTU to refresh its data more often than its
default of about twice a minute, for a program that polls faster than every
35 seconds. It answers with a `CommandAck`; a DTU that refuses is a
`HoymilesError` with stage `"refused"` and the DTU's code in `errCode`.
