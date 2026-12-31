# Design

## Scope

The local protocol of Hoymiles™ DTUs and HMS-W inverters (TCP port 10081), as
the vendor's app speaks it. The first release reads app info (serials,
versions, whether the DTU encrypts), the heartbeat and live data, and turns on
performance mode. Control (power limits, on / off) comes later, once checked
against hardware.

The wire format comes from `hoymiles-wifi` 0.7.4 (MIT,
<https://github.com/suaveolent/hoymiles-wifi>), the only public description
of the protocol, whose authors worked it out; this deck owes it the protocol,
the message layouts and its test vectors. No vendor documentation exists.

## Decisions

- **Frames.** A 10-byte big-endian header (`HM`, command tag, sequence,
  CRC-16/MODBUS, length), then the body. The CRC covers the body, or the
  ciphertext without its 16-byte GCM tag; the length counts the header and
  body but not that tag, so an encrypted frame is 16 bytes longer than its
  length field. A frame is read whole and checked in that order: magic and
  length, then CRC, then decryption.
- **Encryption.** Firmware V01.x encrypts every body with AES-128-GCM, keyed
  from the DTU's 16-byte `enc_rand`: the key is `SHA256³(encRand)[0..16]`, the
  nonce `SHA256³(LE16(tag) LE16(seq) encRand)[20..32]`, the associated data
  `LE16(tag) LE16(seq)`. App info, the heartbeat request and the cloud
  commands stay plaintext, the same set as the Python library.
- **CRC-16/MODBUS in the deck.** Core `crc` has CRC-32 and CRC-64 only; the
  deck computes it itself (check value `0x4B37`).
- **Messages by field number.** Requests are written as the library writes
  them (proto3: fields in number order, zero values left out); replies are
  read field by field into typed structs, unknown fields ignored, so a newer
  firmware's additions do not break a reading. Live data that comes in several
  packages is merged as protobuf's MergeFrom does: repeated fields add up,
  a singular field takes the later package's value.
- **Units.** Values are scaled to their units: power and voltage ÷ 10, current
  ÷ 100, energy in Wh, as hoymetrics reads the PV inputs. For an inverter's
  grid side the usual Hoymiles factors are used (frequency ÷ 100, power factor
  ÷ 1000, temperature and power limit ÷ 10); no source documents them, so the
  hardware check confirms them.
- **One connection per request.** As the vendor's app does: connect, write
  the request, read the 10-byte header, then exactly the rest of the frame it
  announces (not one 1 KiB read, so a long or split reply reads whole), and
  close. Each step has the deadline `timeoutMs`.
- **Pacing in the handle.** A `Dtu` holds a one-slot channel with the last
  sequence number and the time the last exchange ended. A request takes it,
  waits out `MIN_GAP_MS` since that time, and puts it back, so copies of the
  handle and several tasks share one pace and one counter. A clock that went
  back counts as no time passed.
- **The sequence runs on** across requests instead of starting at 1 for each,
  so within one handle the encryption's nonces repeat only when the 16-bit
  counter wraps. Each `open` starts at a random number: a program started
  again and again would otherwise seal its first requests under the same
  nonces every time. That covers restarts only statistically.
- **The reply's sequence is not checked:** whether a DTU echoes the request's is
  not known yet.
- **The reply's tag is checked:** a request's high byte less one (0xA311 is
  answered by 0xA211). The Python library does not check it.
- **The DTU's clock.** Requests that carry a time send the host's clock plus
  `clockOffset`; `openAuto` sets it from app info, since an encrypting DTU may
  refuse a request whose time is off, and leaves it when app info has no
  timestamp. App info itself goes out with the host's
  clock, as in the Python library.
- **Performance mode only.** Of the DTU's commands, the first release sends
  only action 33, which makes it refresh its data more often: a program that
  polls fast needs it, and it changes nothing on the inverter. Power limits
  (one writes the inverter's EEPROM) and on / off wait for a hardware check.
  An acknowledgement with a non-zero `err_code` is stage `"refused"`.
- **No retries.** A request that fails is the caller's to repeat; the deck
  does not know whether a DTU acted on it.
- **One error struct.** Every failure of the deck's own is a `HoymilesError`
  with the stage that caught it.

## Errors

`HoymilesError` (kind `"hoymiles"`): `stage` `"input"` for a value the deck
refuses before anything is sent (a blank host, a port outside 1 to 65535, a
negative deadline, a tag or sequence outside 16 bits, a body too long for the
length field, an `enc_rand` that is not 16 bytes), `"frame"` for a header
without the magic number, a length below the header, a frame whose size
disagrees with its header or a reply with another tag than the request's, `"crc"` for a checksum mismatch, `"decrypt"`
for a body AES-GCM refuses, `"decode"` for a body that is not the message it
should be (not protobuf, a field of the wrong wire type, an empty reply, an
encrypting DTU without a 16-byte `enc_rand`, an acknowledgement of another
action), `"refused"` for a command the DTU answers with an error code (in
`errCode`). `command` names the frame's tag.
A reply past `MAX_PACKAGES` packages or `MAX_FIELDS` fields in one level is
kind `"limit"`. The generic kinds pass on as `net` threw them: `net.NetError`
(kind `"net"`, with `reason`) for a DTU that cannot be reached, `"timeout"`,
`"closed"` for a reply cut short, `"cancelled"`.

## Security and limits

- The protocol's nonce depends only on the tag, the sequence and `enc_rand`,
  so the key is fixed per device and a sequence that comes round again reuses
  nonces. A client starts its sequence at random and keeps it running across
  requests to limit this; with 16 bits, nothing more can be done from this
  side.
- A frame is at most 65535 bytes plus a GCM tag, by the size of its length
  field; a reading at most `MAX_PACKAGES` (64) packages, a message level at
  most `MAX_FIELDS` (65536) fields.

## Testing and validation

`tools/vectors/gen.py` drives hoymiles-wifi 0.7.4's own request methods
against a fake socket with a fixed clock, and answers each request with a
reply framed the way a DTU frames it: every request is what the library sends,
every reply one it accepts, and every damaged reply one it refuses. The
serial numbers and `enc_rand` are made up. `tools/vectors/fixture.j` writes
the result into `src/topics/fixtures/vectors_test.j`, since overlays run from
a copy of `src/` alone.

The overlays build every request byte for byte, read every reply back to its
body, refuse each damaged reply at the stage that catches it, write every
request body as the library does, and read every reply to the values the
library read, live data merged across its two packages. A fake DTU on the
loopback interface, which reads each request with the deck's own frame reader,
answers the client: live data plain and encrypted, `openAuto` learning the key
and the clock, the pacing and the sequence shared by copies and two tasks, and
a stall, a reply cut short, a refused port, another key and another reply tag.

`tools/record.j` records a real DTU for that check: app info, a heartbeat,
live data, performance mode and live data again (with `RECORD_PROBES=1` also
a distant sequence number, a 300 ms gap and a clock an hour off), each reply
read without the deck's assumptions about its size, so an encrypted reply the
deck takes for plaintext is still recorded whole.

Not yet checked against hardware: which replies the DTU encrypts (the heartbeat
reply's tag is outside the library's plaintext set), whether it echoes the
sequence, whether replies ever exceed 1 KiB, and the scale of an inverter's
grid-side values.

## Known limitations and open questions

- No control yet beyond performance mode: power limits and on / off come
  later.
- A DTU is reached by host and port only; binding to a local address is not
  offered (core `net.ConnectOptions` has no source address).

## Dependencies on the interpreter

Floor `>=0.31.0`, for `net.connect` and `protobuf.decode` with options. Also `crypto.encrypt` / `decrypt` with `"aes-gcm"` and associated
data, `hash.compute("sha256")`, the `binary` integer readers and writers, and
the `protobuf` library (its field cap), `net` with separate
read and write deadlines and `readN`, `channel`, and `time.unixMilliseconds`.
Capability `net`, so the default `jennifer` binary only.
