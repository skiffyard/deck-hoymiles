<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Errors

Every failure the deck raises itself is a `hoymiles.HoymilesError` (kind
`"hoymiles"`). Its `stage` says where it failed and `command` names the frame's
command tag; the message starts with `hoymiles: `.

| `stage` | When |
|---|---|
| `"input"` | a value the deck refuses before anything is sent: a blank host, a port outside 1 to 65535, a negative deadline, an `enc_rand` that is not 16 bytes |
| `"frame"` | a reply without the `HM` magic number, with a length below its header or other than what arrived, or with another command tag than the request's |
| `"crc"` | the reply's CRC-16/MODBUS does not match |
| `"decrypt"` | the reply does not decrypt: another `enc_rand` (the DTU was reset, or the wrong one was given), or a damaged frame |
| `"decode"` | the body is not the message it should be: not protobuf, a field of the wrong type, an empty reply, an encrypting DTU without a 16-byte `enc_rand` |
| `"refused"` | the DTU answered a command with an error code, which is in `errCode` |

The kinds every library shares pass on unchanged:

| Kind | When |
|---|---|
| `"net"` | a `net.NetError`: the DTU cannot be reached (`reason` `"refused"`, `"unreachable"`, `"dns"`, ...); an HMS-W inverter is offline at night |
| `"timeout"` | no connection or no reply within `timeoutMs` |
| `"closed"` | the DTU hung up in the middle of a reply |
| `"limit"` | a reading of more than `MAX_PACKAGES` packages, or more than `MAX_FIELDS` fields in one message level |
| `"cancelled"` | the task running the request was cancelled |

The deck never retries: a request that fails is the caller's to repeat.

```jennifer
use io;
import "@skiffyard/hoymiles/" as hoymiles;

try {
    def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options("192.168.1.40"));
    io.printf("%f|prec=1 W\n", hoymiles.realData($dtu).powerW);
} catch (e) {
    if ($e.kind == "net" or $e.kind == "timeout") {
        io.printf("offline\n");
    } elseif ($e.kind == hoymiles.ERROR_KIND) {
        io.printf("the DTU's answer was unusable (%s): %s\n", $e.stage, $e.message);
    } else {
        throw $e;
    }
}
```
