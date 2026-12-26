# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0
# pragma-jennifer-capability: net

/**
 * Hoymiles DTUs and HMS-W inverters over their local port (TCP 10081): the
 * framing, the CRC-16/MODBUS check and the AES-128-GCM encryption that
 * firmware V01.x requires.
 *
 * The wire format follows hoymiles-wifi 0.7.4 (MIT), the only public
 * description of the protocol; the test vectors in `topics/fixtures/` were
 * produced by that library (`tools/vectors/`).
 *
 * Topics, spliced in order:
 *   frame   the 10-byte header, CRC-16/MODBUS, building and reading a frame
 *   crypt   the key, nonce and associated data, sealing and opening a body
 *   messages  the protobuf bodies: requests written, replies read into structs
 *   client  options, one paced connection per request, app info, live data
 *
 * Every failure the deck raises itself is a `HoymilesError`; the generic kinds
 * (`"limit"`, `"timeout"`, `"closed"`, `"cancelled"`, and `net.NetError`) pass
 * on unchanged.
 * @module hoymiles
 * @license LGPL-3.0-only
 * @see https://github.com/suaveolent/hoymiles-wifi
 */
use binary;
use channel;
use convert;
use crypto;
use encoding;
use hash;
use io;
use json;
use lists;
use maps;
use math;
use net;
use protobuf;
use strings;
use time;

/** The `kind` of every `HoymilesError`. */
export def const ERROR_KIND as string init "hoymiles";

/**
 * A failure of the deck's own: a reply it cannot accept, or input it refuses.
 * Every error of kind `"hoymiles"` is one, so its fields are safe to read once
 * the kind matches.
 *
 * @field kind {string} always `"hoymiles"`
 * @field message {string} `hoymiles: ` and what failed
 * @field command {int} the command tag of the frame concerned; 0 for input the
 *   deck refuses before building one
 * @field stage {string} where it failed: `"input"` (a caller's value),
 *   `"frame"` (the header, the magic or the length), `"crc"` (the checksum),
 *   `"decrypt"` (AES-GCM refused the body), `"decode"` (the body is not the
 *   message it should be), `"refused"` (the DTU answered a command with an
 *   error code)
 * @field errCode {int} the DTU's error code when `stage` is `"refused"`, else 0
 */
export def struct HoymilesError {
    kind as string,
    message as string,
    command as int,
    stage as string,
    errCode as int
};

/**
 * Raise a `HoymilesError`.
 *
 * @param stage {string} where it failed (see `HoymilesError`)
 * @param command {int} the command tag concerned, or 0
 * @param message {string} what failed, without the `hoymiles: ` prefix
 * @throws {HoymilesError} always
 */
func fail(stage as string, command as int, message as string) {
    throw HoymilesError{
        kind: ERROR_KIND,
        message: "hoymiles: " + $message,
        command: $command,
        stage: $stage,
        errCode: 0
    };
}

/**
 * A command tag as hex, for messages: `0xa311`.
 *
 * @param tag {int} the tag
 * @return {string} the tag in hex, four digits
 */
func tagText(tag as int) {
    return io.sprintf("0x%d|base=16|pad=4|fill=0", $tag);
}

include "topics/frame.j";
include "topics/crypt.j";
include "topics/messages.j";
include "topics/client.j";
