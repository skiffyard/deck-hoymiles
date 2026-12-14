<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# @skiffyard/hoymiles

A client for Hoymiles™ DTUs and HMS-W inverters with built-in Wi-Fi, over the
local TCP port 10081 the vendor's app uses. It speaks the protocol of the
`hoymiles-wifi` Python library: a 10-byte header with a CRC-16/MODBUS check,
protobuf bodies, and the AES-128-GCM encryption that firmware V01.x requires.

It reads app info, the heartbeat and live data, and turns on performance mode,
on DTUs with and without encryption. Power limits and on / off come in a later
version.

## Conventions

```jennifer
use io;
import "@skiffyard/hoymiles/" as hoymiles;

# app info first: it says whether the DTU encrypts, and what its clock reads
def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options("192.168.1.40"));
def now as hoymiles.RealData init hoymiles.realData($dtu);
io.printf("%f|prec=1 W\n", $now.powerW);
for (def p in $now.ports) {
    io.printf("%s port %d: %f|prec=1 W, %f|prec=1 V\n", $p.serial, $p.port, $p.powerW, $p.voltageV);
}
```

Each request opens its own connection, and requests to one DTU are at least
two seconds apart (`MIN_GAP_MS`), as the DTU expects. The DTU refreshes its
data about twice a minute; polling more often than about every 30 seconds may
stop it reporting to the vendor's cloud.

## Guides

| Page | What it covers |
|---|---|
| [Connecting](connecting.md) | plaintext and encrypted DTUs, `openAuto`, the clock, options, pacing, the DTU at night |
| [Live data](live-data.md) | what a reading holds, its units, serial numbers, performance mode |
| [Errors](errors.md) | `HoymilesError` and its stages, the generic kinds |
| [Cheatsheet](cheatsheet.md) | every export |
| [Design](design.md) | the protocol, the decisions, what is tested and what is still to confirm |

Every failure the deck raises itself is a `hoymiles.HoymilesError`
(kind `"hoymiles"`), whose `stage` says where it failed: `"input"`,
`"frame"`, `"crc"`, `"decrypt"`, `"decode"` or `"refused"`. The generic kinds pass on
unchanged: `net.NetError` (kind `"net"`) when the DTU cannot be reached (an
HMS-W inverter switches its Wi-Fi off at night), `"timeout"` when it does not
answer within `TIMEOUT_MS`, `"closed"` when it hangs up mid-reply, and
`"limit"` for a reply past `MAX_PACKAGES` or `MAX_FIELDS`.

## Trademarks

Hoymiles™ is a trademark of Hoymiles Power Electronics Inc. Other product and
company names may be trademarks of their respective owners. They are used only
to identify the products this deck works with. This deck is an independent
project, not affiliated with, sponsored or endorsed by Hoymiles Power
Electronics Inc.
