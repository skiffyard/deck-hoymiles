# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The key, nonce and associated data against the golden vectors, and the body
# cipher both ways.

func testKeyAndNoncesMatchTheVectors() {
    def v as json.Value init vectors();
    def encRand as bytes init hexAt($v, "/crypto/encRand");
    testing.assertEqual(encoding.toText("hex", keyOf($encRand)), json.asString($v, "/crypto/key"));
    def n as int init json.length($v, "/crypto/nonces");
    testing.assertTrue($n >= 4);
    for (def i in 0..$n) {
        def at as string init "/crypto/nonces/" + convert.toString($i);
        def tag as int init json.asInt($v, $at + "/tag");
        def seq as int init json.asInt($v, $at + "/seq");
        testing.assertEqual(
            encoding.toText("hex", nonceOf($encRand, $tag, $seq)),
            json.asString($v, $at + "/nonce"));
        testing.assertEqual(
            encoding.toText("hex", aadOf($tag, $seq)),
            json.asString($v, $at + "/aad"));
    }
}

func testWhichTagsAreEncrypted() {
    def encRand as bytes init hexAt(vectors(), "/crypto/encRand");
    def none as bytes init encoding.fromText("hex", "");
    for (def tag in [0x2305, 0x2205, 0xA301, 0xA201, 0xA302]) {
        testing.assertFalse(sealedTag($tag, $encRand));
    }
    for (def tag in [0xA311, 0xA211, 0xA305, 0xA205]) {
        testing.assertTrue(sealedTag($tag, $encRand));
        testing.assertFalse(sealedTag($tag, $none));
    }
}

func testABodyOpensOnlyUnderItsOwnTagSequenceAndKey() {
    def encRand as bytes init hexAt(vectors(), "/crypto/encRand");
    def body as bytes init encoding.encode("utf-8", "live data");
    def box as bytes init sealBody($encRand, 0xA211, 7, $body);
    testing.assertEqual(len($box), len($body) + GCM_TAG_SIZE);
    testing.assertEqual(openBody($encRand, 0xA211, 7, $box), $body);
    def other as bytes init encoding.fromText("hex", "ffeeddccbbaa99887766554433221100");
    for (def attempt in [[0xA211, 8], [0xA311, 7]]) {
        def stage as string init "opened";
        try {
            openBody($encRand, $attempt[0], $attempt[1], $box);
        } catch (e) {
            testing.assertEqual($e.command, $attempt[0]);
            $stage = $e.stage;
        }
        testing.assertEqual($stage, "decrypt");
    }
    def stage as string init "opened";
    try {
        openBody($other, 0xA211, 7, $box);
    } catch (e) {
        $stage = $e.stage;
    }
    testing.assertEqual($stage, "decrypt");
}

func testEncRandIsEmptyOrSixteenBytes() {
    for (def size in [1, 15, 17, 32]) {
        def stage as string init "accepted";
        try {
            checkEncRand(encoding.encode("utf-8", strings.replicate("k", $size)));
        } catch (e) {
            $stage = $e.stage;
        }
        testing.assertEqual([$size, $stage], [$size, "input"]);
    }
    checkEncRand(encoding.fromText("hex", ""));
    checkEncRand(encoding.encode("utf-8", strings.replicate("k", ENC_RAND_SIZE)));
}
