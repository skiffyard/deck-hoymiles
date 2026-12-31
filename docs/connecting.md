# Connecting

A DTU listens on TCP port 10081 of its Wi-Fi address: the DTU-Lite, -Pro and
-WLite sticks, and the DTU built into an HMS-W inverter (HMS-800W-2T and its
siblings). Give it a fixed address in your router, so a program finds it
after a restart.

## Encrypted or not

Firmware V00.x speaks in plaintext. Firmware V01.x encrypts every request and
reply with AES-128-GCM under a key derived from a value the DTU gives out in
its app info (`enc_rand`), which is itself never encrypted. `openAuto` asks
for app info first and sets everything from the answer:

```jennifer
import "@skiffyard/hoymiles/" as hoymiles;

def dtu as hoymiles.Dtu init hoymiles.openAuto(hoymiles.options("192.168.1.40"));
```

That costs one request at the start. A program that keeps the value can open
without it, which `open` does: nothing is sent until the first request.

```jennifer
import "@skiffyard/hoymiles/" as hoymiles;

def info as hoymiles.AppInfo init hoymiles.appInfo(hoymiles.open(hoymiles.options("192.168.1.40")));
# ... keep $info.encRand, then later:
def o as hoymiles.Options init hoymiles.withEncryption(hoymiles.options("192.168.1.40"), $info.encRand);
def dtu as hoymiles.Dtu init hoymiles.open($o);
```

`withEncryption` with empty bytes is a plaintext DTU, the default.

## The DTU's clock

Requests that carry a time send the host's clock plus `clockOffset`, the DTU's
clock minus the host's, in seconds. An encrypting DTU may refuse a request
whose time is far off; `openAuto` measures the offset from app info, and
keeps the one in the options when the DTU does not report its clock.
`withClockOffset` sets it by hand.

## Options

| Builder | Default | Sets |
|---|---|---|
| `options(host)` | | the host name or address; port 10081, a 10 s deadline, no encryption, no clock offset |
| `withPort(o, port)` | `PORT` (10081) | the port, 1 to 65535 |
| `withTimeout(o, ms)` | `TIMEOUT_MS` (10000) | the deadline for connecting and for each read and write; 0 for the default |
| `withEncryption(o, encRand)` | empty | the DTU's 16-byte `enc_rand` |
| `withClockOffset(o, seconds)` | 0 | the DTU's clock minus the host's |

`open` and `openAuto` check the options again, hand-built ones included: a
`timeoutMs` of 0 is the default, any other bad value a `HoymilesError` of stage
`"input"`.

An IPv6 address may be given bare (`fe80::1`) or in brackets.

## Pacing

Each request opens its own connection, as the vendor's app does, and requests
to one DTU are at least `MIN_GAP_MS` (2 s) apart, counted from the end of the
previous one. The handle holds that pace: copies of a `Dtu`, and calls from
several tasks, share it and take turns, and they share the sequence number the
encryption depends on. Open one `Dtu` per DTU and pass it around.

The DTU refreshes its data about twice a minute. Polling more often than about
every 30 seconds may stop it reporting to the vendor's cloud. For faster
readings, `enablePerformanceMode` asks it to refresh more often; it forgets
that when it restarts, so a program that polls fast sends it again now and
then.

## Night

An HMS-W inverter powers its Wi-Fi from the panels, so after sunset the DTU
is gone from the network. A request then fails with kind `"timeout"` when
nothing answers within the deadline, or a `net.NetError` (kind `"net"`, its
`reason` `"unreachable"` or `"refused"`) when the network says so at once.
Treat both as "offline", not as a failure of the program. A DTU stick on mains
power probably keeps answering, with zero power; that is to be confirmed.
