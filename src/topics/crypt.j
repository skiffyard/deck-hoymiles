# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0

# AES-128-GCM, as firmware V01.x requires it. Everything derives from the
# DTU's 16-byte `enc_rand` (its app info, field 27), with SHA-256 applied three
# times (SHA256^3):
#
#   key    SHA256^3(encRand)[0..16]
#   nonce  SHA256^3(LE16(tag) LE16(seq) encRand)[20..32]
#   aad    LE16(tag) LE16(seq)
#
# The nonce depends only on the tag, the sequence and encRand, so a sequence
# that starts again reuses nonces under the same key: the protocol's weakness,
# which a client limits by keeping its sequence running across requests.

/** The size of `enc_rand`, and so of a key source the deck accepts. */
def const ENC_RAND_SIZE as int init 16;

/** The size of the GCM tag appended to an encrypted body. */
def const GCM_TAG_SIZE as int init 16;

/**
 * The command tags never encrypted, even on an encrypted DTU: app info (the
 * request and its reply), the heartbeat request, and the cloud commands
 * (on / off, reboot, restart) with their reply. The same set as
 * hoymiles-wifi's `NOT_ENCRYPTED_COMMANDS`.
 */
def const PLAINTEXT_TAGS as list of int init [0x2305, 0x2205, 0xA301, 0xA201, 0xA302];

/**
 * Check a DTU's `enc_rand`: empty for a plaintext DTU, 16 bytes otherwise.
 *
 * @param encRand {bytes} the value
 * @throws {HoymilesError} stage `"input"` for any other length
 */
func checkEncRand(encRand as bytes) {
    if (len($encRand) != 0 and len($encRand) != ENC_RAND_SIZE) {
        fail("input", 0, "enc_rand is 16 bytes, got " + convert.toString(len($encRand)));
    }
}

/**
 * Whether a frame with this tag carries an encrypted body: the DTU has an
 * `enc_rand` and the tag is not one of `PLAINTEXT_TAGS`.
 *
 * @param tag {int} the command tag
 * @param encRand {bytes} the DTU's `enc_rand`, or empty for a plaintext DTU
 * @return {bool} true when the body is encrypted
 * @throws {HoymilesError} stage `"input"` for an `encRand` that is not empty
 *   or 16 bytes
 */
func sealedTag(tag as int, encRand as bytes) as bool {
    checkEncRand($encRand);
    return len($encRand) == ENC_RAND_SIZE and not lists.contains(PLAINTEXT_TAGS, $tag);
}

/**
 * SHA-256 applied three times.
 *
 * @param data {bytes} the input
 * @return {bytes} the 32-byte digest
 */
func sha256x3(data as bytes) as bytes {
    return hash.compute("sha256", hash.compute("sha256", hash.compute("sha256", $data)));
}

/**
 * The tag and sequence as the cipher binds them: both little-endian.
 *
 * @param tag {int} the command tag
 * @param seq {int} the sequence number
 * @return {bytes} 4 bytes, `LE16(tag) LE16(seq)`
 */
func aadOf(tag as int, seq as int) as bytes {
    return binary.join([binary.fromUint("le", $tag, 2), binary.fromUint("le", $seq, 2)]);
}

/**
 * The AES-128 key of a DTU.
 *
 * @param encRand {bytes} its 16-byte `enc_rand`
 * @return {bytes} the 16-byte key
 */
func keyOf(encRand as bytes) as bytes {
    return sha256x3($encRand)[0..16];
}

/**
 * The nonce of one frame.
 *
 * @param encRand {bytes} the DTU's 16-byte `enc_rand`
 * @param tag {int} the frame's command tag
 * @param seq {int} the frame's sequence number
 * @return {bytes} the 12-byte nonce
 */
func nonceOf(encRand as bytes, tag as int, seq as int) as bytes {
    return sha256x3(binary.join([aadOf($tag, $seq), $encRand]))[20..32];
}

/**
 * Encrypt a body.
 *
 * @param encRand {bytes} the DTU's 16-byte `enc_rand`
 * @param tag {int} the frame's command tag
 * @param seq {int} the frame's sequence number
 * @param body {bytes} the plaintext
 * @return {bytes} the ciphertext followed by the 16-byte GCM tag
 */
func sealBody(encRand as bytes, tag as int, seq as int, body as bytes) as bytes {
    return crypto.encrypt(
        "aes-gcm",
        $body,
        keyOf($encRand),
        nonceOf($encRand, $tag, $seq),
        aadOf($tag, $seq));
}

/**
 * Decrypt a body, checking its GCM tag.
 *
 * @param encRand {bytes} the DTU's 16-byte `enc_rand`
 * @param tag {int} the frame's command tag
 * @param seq {int} the frame's sequence number
 * @param box {bytes} the ciphertext followed by its 16-byte GCM tag
 * @return {bytes} the plaintext
 * @throws {HoymilesError} stage `"decrypt"` when the body does not
 *   authenticate: another `enc_rand`, another tag or sequence, or damage
 */
func openBody(encRand as bytes, tag as int, seq as int, box as bytes) as bytes {
    try {
        return crypto.decrypt(
            "aes-gcm",
            $box,
            keyOf($encRand),
            nonceOf($encRand, $tag, $seq),
            aadOf($tag, $seq));
    } catch (e) {
        # the generic kinds (a cancelled task, say) pass on as they are
        if ($e.kind != "crypto") {
            throw $e;
        }
        fail(
            "decrypt",
            $tag,
            tagText($tag) + ": the body does not decrypt (another enc_rand, " +
                "or a damaged frame)");
    }
    return $box;
}
