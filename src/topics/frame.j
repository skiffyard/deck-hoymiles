# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The frame: a 10-byte big-endian header, then the body.
#
#   0  2  "HM"
#   2  2  command tag (0xA3xx, 0x23xx from the app; the high byte minus one in
#         the reply)
#   4  2  sequence number
#   6  2  CRC-16/MODBUS over the body, or over the ciphertext without its
#         16-byte GCM tag when the body is encrypted
#   8  2  length: 10 + the body, not counting a GCM tag, so an encrypted frame
#         on the wire is `length + 16` bytes
#  10  n  the body: protobuf, or AES-GCM ciphertext followed by its tag

/** The size of a frame header. */
def const HEADER_SIZE as int init 10;

/** The magic number every frame starts with, `"HM"`. */
def const MAGIC as int init 0x484D;

/** The largest value of a 16-bit header field. */
def const MAX_U16 as int init 0xFFFF;

/**
 * A frame read back: its header fields and its plaintext body.
 *
 * @field tag {int} the command tag
 * @field seq {int} the sequence number
 * @field body {bytes} the body, decrypted when it was encrypted
 */
def struct Frame {
    tag as int,
    seq as int,
    body as bytes
};

/**
 * The CRC of each single byte: the reflected polynomial 0xA001, eight rounds.
 *
 * @return {list of int} 256 values
 */
func crcTable() as list of int {
    def out as list of int init [];
    for (def n in 0..256) {
        def crc as int init $n;
        for (def bit in 0..8) {
            if (($crc & 1) == 1) {
                $crc = ($crc >> 1) ^ 0xA001;
            } else {
                $crc = $crc >> 1;
            }
        }
        $out[] = $crc;
    }
    return $out;
}

/** `crcTable`, computed once. */
def const CRC_TABLE as list of int init crcTable();

/**
 * CRC-16/MODBUS: the reflected polynomial 0xA001, initial value 0xFFFF, no
 * final XOR. The check value of `"123456789"` is 0x4B37.
 *
 * @param data {bytes} the bytes
 * @return {int} the CRC, 0 to 0xFFFF
 */
func crc16(data as bytes) as int {
    def crc as int init 0xFFFF;
    for (def b in $data) {
        $crc = ($crc >> 8) ^ CRC_TABLE[($crc ^ $b) & 0xFF];
    }
    return $crc;
}

/**
 * Check a header field fits its two bytes.
 *
 * @param what {string} the field, for the message
 * @param value {int} its value
 * @param tag {int} the command tag concerned, for the error
 * @throws {HoymilesError} stage `"input"` when it is outside 0 to 0xFFFF
 */
func checkU16(what as string, value as int, tag as int) {
    if ($value < 0 or $value > MAX_U16) {
        fail("input", $tag, $what + " " + convert.toString($value) + " is not 0 to 65535");
    }
}

/**
 * The frame for a body: the header, then the body, encrypted when
 * `sealedTag` says the tag is.
 *
 * @param tag {int} the command tag
 * @param seq {int} the sequence number
 * @param body {bytes} the plaintext body (a protobuf message)
 * @param encRand {bytes} the DTU's 16-byte `enc_rand`, or empty for a
 *   plaintext DTU
 * @return {bytes} the frame as it goes on the wire
 * @throws {HoymilesError} stage `"input"` for a tag or sequence outside 16
 *   bits, a body too long for the length field, or an `encRand` that is not
 *   empty or 16 bytes
 */
func buildFrame(tag as int, seq as int, body as bytes, encRand as bytes) as bytes {
    checkU16("the command tag", $tag, $tag);
    checkU16("the sequence number", $seq, $tag);
    if (HEADER_SIZE + len($body) > MAX_U16) {
        fail(
            "input",
            $tag,
            tagText($tag) + ": a body of " + convert.toString(len($body)) +
                " bytes does not fit a frame");
    }
    def payload as bytes init $body;
    def checked as bytes init $body;
    if (sealedTag($tag, $encRand)) {
        $payload = sealBody($encRand, $tag, $seq, $body);
        $checked = $payload[0..len($payload) - GCM_TAG_SIZE];
    }
    return binary.join([
        binary.fromUint("be", MAGIC, 2),
        binary.fromUint("be", $tag, 2),
        binary.fromUint("be", $seq, 2),
        binary.fromUint("be", crc16($checked), 2),
        binary.fromUint("be", HEADER_SIZE + len($body), 2),
        $payload
    ]);
}

/**
 * The size of the whole frame a header announces: its length field, plus the
 * GCM tag when the frame is encrypted. A reader takes the header first, then
 * exactly this many bytes less the header.
 *
 * @param header {bytes} at least the first 10 bytes of a frame
 * @param encRand {bytes} the DTU's `enc_rand`, or empty for a plaintext DTU
 * @return {int} the frame's size in bytes
 * @throws {HoymilesError} stage `"frame"` for a header that is short, lacks
 *   the magic number or announces less than a header; stage `"input"` for an
 *   `encRand` that is not empty or 16 bytes
 */
func frameSize(header as bytes, encRand as bytes) as int {
    if (len($header) < HEADER_SIZE) {
        fail("frame", 0, "a frame header is 10 bytes, got " + convert.toString(len($header)));
    }
    def tag as int init binary.readUint("be", $header, 2, 2);
    if (binary.readUint("be", $header, 0, 2) != MAGIC) {
        fail("frame", $tag, "the frame does not start with HM");
    }
    def length as int init binary.readUint("be", $header, 8, 2);
    if ($length < HEADER_SIZE) {
        fail(
            "frame",
            $tag,
            tagText($tag) + ": the header announces " +
                convert.toString($length) + " bytes, less than itself");
    }
    if (sealedTag($tag, $encRand)) {
        return $length + GCM_TAG_SIZE;
    }
    return $length;
}

/**
 * Read a whole frame: the header, the CRC, and the body, decrypted when the
 * tag is one the DTU encrypts.
 *
 * @param raw {bytes} the frame, exactly as long as its header announces
 * @param encRand {bytes} the DTU's `enc_rand`, or empty for a plaintext DTU
 * @return {Frame} the header fields and the plaintext body
 * @throws {HoymilesError} stage `"frame"` for a short frame, a missing magic
 *   number or a length that disagrees with the frame; `"crc"` for a checksum
 *   mismatch; `"decrypt"` for a body AES-GCM refuses; `"input"` for an
 *   `encRand` that is not empty or 16 bytes
 */
func readFrame(raw as bytes, encRand as bytes) as Frame {
    def size as int init frameSize($raw, $encRand);
    def tag as int init binary.readUint("be", $raw, 2, 2);
    if (len($raw) != $size) {
        fail(
            "frame",
            $tag,
            tagText($tag) + ": the frame is " + convert.toString(len($raw)) +
                " bytes, its header announces " + convert.toString($size));
    }
    def seq as int init binary.readUint("be", $raw, 4, 2);
    def length as int init binary.readUint("be", $raw, 8, 2);
    def want as int init binary.readUint("be", $raw, 6, 2);
    def got as int init crc16($raw[HEADER_SIZE..$length]);
    if ($got != $want) {
        fail(
            "crc",
            $tag,
            tagText($tag) + ": CRC " + io.sprintf("0x%d|base=16|pad=4|fill=0", $got) +
                ", the header says " + io.sprintf("0x%d|base=16|pad=4|fill=0", $want));
    }
    if (sealedTag($tag, $encRand)) {
        return Frame{
            tag: $tag,
            seq: $seq,
            body: openBody($encRand, $tag, $seq, $raw[HEADER_SIZE..])
        };
    }
    return Frame{tag: $tag, seq: $seq, body: $raw[HEADER_SIZE..]};
}
