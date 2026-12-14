# @skiffyard/hoymiles

[![test](https://github.com/skiffyard/deck-hoymiles/actions/workflows/test.yml/badge.svg)](https://github.com/skiffyard/deck-hoymiles/actions/workflows/test.yml)
[![Documentation](https://img.shields.io/badge/docs-github%20pages-blue)](https://skiffyard.github.io/deck-hoymiles/)
[![release](https://img.shields.io/github/v/release/skiffyard/deck-hoymiles)](https://github.com/skiffyard/deck-hoymiles/releases/latest)

A [Jennifer](https://jennifer-lang.dev/) client for Hoymiles™ DTUs and HMS-W
inverters over their local port: the protocol of the `hoymiles-wifi` Python
library, with its CRC-16/MODBUS frames and the AES-128-GCM encryption firmware
V01.x requires. It reads app info, the heartbeat and live data, and turns on
performance mode; power limits and on / off come in a later version.

**[Documentation](https://skiffyard.github.io/deck-hoymiles/)**

## Install

```sh
jvc add @skiffyard/hoymiles
```

This vendors the deck to `vendor/skiffyard/hoymiles/`. Without `jvc`, unpack the
`src/` subtree of a release archive (`skiffyard-hoymiles-<version>.tar.gz`) there.

## Usage

```jennifer
use io;
import "@skiffyard/hoymiles/" as hoymiles;

def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options("192.168.1.40"));
io.printf("%f|prec=1 W\n", hoymiles.realData($dtu).powerW);
```

## Requirements

Jennifer 0.30.0 or newer, the default `jennifer` binary (not `jennifer-tiny`),
and the `net` capability: the client connects to the DTU over TCP.

## Development

```sh
tools/check-all.sh                   # the full gate, as CI runs it
jennifer test src/hoymiles_test.j      # the test overlay
tools/check-docs.sh                  # docs against the code
tools/pack.sh dist                   # build the release archive
jennifer run tools/vectors/fixture.j # rewrite the test fixtures from tools/vectors/vectors.json
DTU_HOST=192.168.1.40 jennifer run tools/record.j   # record a real DTU's frames (read-only)
```

`tools/record.j` writes its recording under `~/.cache`: it holds the DTU's
key and serial numbers, so it is never committed.

## Licence

LGPL-3.0-only, see [LICENSE](LICENSE). Copyright (C) 2026 mplx &lt;mplx@jennifer-lang.dev&gt;.

`tools/check-headers.sh` checks every source file's SPDX header against
`deck.toml`.

## Trademarks

Hoymiles™ is a trademark of Hoymiles Power Electronics Inc. Other product and
company names may be trademarks of their respective owners. They are used only
to identify the products this deck works with. This deck is an independent
project, not affiliated with, sponsored or endorsed by Hoymiles Power
Electronics Inc.
