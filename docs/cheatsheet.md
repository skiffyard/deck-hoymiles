<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# hoymiles cheatsheet

Every export of `@skiffyard/hoymiles`.

```jennifer
import "@skiffyard/hoymiles/" as hoymiles;
```

## Connecting

| Function | Returns | Does |
|---|---|---|
| `options(host)` | `Options` | a DTU at `host`: port `PORT`, deadline `TIMEOUT_MS`, no encryption, no clock offset |
| `withPort(o, port)` | `Options` | another port, 1 to 65535 |
| `withTimeout(o, ms)` | `Options` | another deadline for connecting and each read and write; 0 for `TIMEOUT_MS` |
| `withEncryption(o, encRand)` | `Options` | the DTU's 16-byte `enc_rand` (`AppInfo.encRand`); empty for a plaintext DTU |
| `withClockOffset(o, seconds)` | `Options` | the DTU's clock minus the host's |
| `open(o)` | `Dtu` | a DTU to talk to; nothing is sent yet |
| `openAuto(o)` | `Dtu` | asks for app info first and sets the encryption and the clock offset from it |

## Reading

| Function | Returns | Does |
|---|---|---|
| `appInfo(d)` | `AppInfo` | serials, versions, whether it encrypts, its clock; never encrypted |
| `realData(d)` | `RealData` | live data, every package of the reading merged |
| `heartbeat(d)` | `Heartbeat` | a cheap request that shows the DTU answers |
| `enablePerformanceMode(d)` | `CommandAck` | asks the DTU to refresh its data more often (action 33) |

Requests to one DTU are paced: at least `MIN_GAP_MS` from the end of one to
the start of the next. Copies of a `Dtu` share the pacing and the sequence
number, and calls from several tasks take turns.

## Constants

| Name | Value | Meaning |
|---|---|---|
| `ERROR_KIND` | `"hoymiles"` | the `kind` of every `HoymilesError` |
| `PORT` | `10081` | the DTU's local port |
| `MIN_GAP_MS` | `2000` | the least time between two requests to one DTU, ms |
| `TIMEOUT_MS` | `10000` | the default deadline for connecting and each read and write, ms |
| `MAX_PACKAGES` | `64` | the most live-data packages a DTU may announce; more is `"limit"` |
| `MAX_FIELDS` | `65536` | the most fields one message level may hold; more is `"limit"` |

## Data

### `Options`

| Field | Meaning |
|---|---|
| `host as string` | the DTU's host name or IP address |
| `port as int` | its port |
| `timeoutMs as int` | the deadline for connecting and each read and write, ms |
| `encRand as bytes` | the DTU's 16-byte `enc_rand` when it encrypts; empty otherwise |
| `clockOffset as int` | the DTU's clock minus the host's, seconds |

### `Dtu`

| Field | Meaning |
|---|---|
| `opts as Options` | how to reach it |
| `gapMs as int` | the least time between two requests, ms (`MIN_GAP_MS`) |
| `pacing as channel of Pacing` | internal: the sequence number and the time of the last exchange |

### `AppInfo`

| Field | Meaning |
|---|---|
| `dtuSerial as string` | the DTU's serial number |
| `timestamp as int` | the DTU's clock, Unix seconds |
| `dtuSwVersion as int` | the DTU's firmware version, as the DTU encodes it |
| `dtuHwVersion as int` | the DTU's hardware version |
| `encrypted as bool` | whether the DTU encrypts (firmware V01.x) |
| `encRand as bytes` | the 16 bytes its key derives from; empty when it does not encrypt |
| `inverters as list of InverterInfo` | the inverters it serves |

### `InverterInfo`

| Field | Meaning |
|---|---|
| `serial as string` | the inverter's serial number, lowercase hex |
| `swVersion as int` | its firmware version |
| `hwVersion as int` | its hardware version |
| `hwPartNumber as int` | its hardware part number |
| `gridProfileCode as int` | its grid profile code |
| `gridProfile as int` | its grid profile |

### `RealData`

| Field | Meaning |
|---|---|
| `dtuSerial as string` | the DTU's serial number |
| `timestamp as int` | when the DTU took the reading, Unix seconds |
| `firmware as int` | the DTU's firmware version |
| `powerW as float` | the power of every inverter together, W |
| `dailyEnergyWh as int` | their energy today, Wh |
| `ports as list of PvPort` | every PV input, in the DTU's order |
| `inverters as list of Inverter` | every single-phase inverter |

### `PvPort`

| Field | Meaning |
|---|---|
| `serial as string` | the inverter's serial number, lowercase hex |
| `port as int` | the input, from 1 |
| `voltageV as float` | its voltage, V |
| `currentA as float` | its current, A |
| `powerW as float` | its power, W |
| `energyTotalWh as int` | its lifetime energy, Wh |
| `energyDailyWh as int` | its energy today, Wh |
| `errorCode as int` | its error code; 0 for none |

### `Inverter`

| Field | Meaning |
|---|---|
| `serial as string` | its serial number, lowercase hex |
| `firmware as int` | its firmware version |
| `voltageV as float` | grid voltage, V |
| `frequencyHz as float` | grid frequency, Hz |
| `activePowerW as float` | active power, W |
| `reactivePowerVar as float` | reactive power, var |
| `currentA as float` | grid current, A |
| `powerFactor as float` | power factor, 0 to 1 |
| `temperatureC as float` | temperature, °C |
| `warnings as int` | its warning count |
| `linkStatus as int` | its link status |
| `powerLimitPct as float` | its power limit, % of its rating |

### `CommandAck`

| Field | Meaning |
|---|---|
| `dtuSerial as string` | the DTU's serial number |
| `time as int` | the DTU's clock, Unix seconds |
| `action as int` | the command's action |
| `tid as int` | the transaction id the DTU gives it |

### `Heartbeat`

| Field | Meaning |
|---|---|
| `dtuSerial as string` | the DTU's serial number |
| `deviceSerial as string` | the device serial number it reports, if any |
| `time as int` | the DTU's clock, Unix seconds |
| `csq as int` | its signal quality |

## Errors

### `HoymilesError`

| Field | Meaning |
|---|---|
| `kind as string` | always `"hoymiles"` |
| `message as string` | `hoymiles: ` and what failed |
| `command as int` | the command tag of the frame concerned; 0 for input refused before one is built |
| `stage as string` | `"input"`, `"frame"`, `"crc"`, `"decrypt"`, `"decode"` or `"refused"` ([Errors](errors.md)) |
| `errCode as int` | the DTU's error code when `stage` is `"refused"`, else 0 |
