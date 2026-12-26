# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# Framing against the golden vectors: every request byte for byte as
# hoymiles-wifi builds it, every reply read back to its body, every damaged
# reply refused at the stage that catches it.

func testCrcMatchesTheVectors() {
    def v as json.Value init vectors();
    def n as int init json.length($v, "/crc16modbus");
    testing.assertTrue($n > 0);
    for (def i in 0..$n) {
        def at as string init "/crc16modbus/" + convert.toString($i);
        testing.assertEqual(crc16(hexAt($v, $at + "/data")), json.asInt($v, $at + "/crc"));
    }
    # the catalogue's check value
    testing.assertEqual(crc16(encoding.encode("utf-8", "123456789")), 0x4B37);
}

func testRequestsAreBuiltByteForByte() {
    def v as json.Value init vectors();
    def built as int init 0;
    for (def scenario in ["plain", "encrypted"]) {
        def encRand as bytes init encRandOf($v, $scenario);
        for (def s in 0..json.length($v, "/" + $scenario)) {
            def steps as string init "/" + $scenario + "/" + convert.toString($s) + "/frames";
            for (def f in 0..json.length($v, $steps)) {
                def at as string init $steps + "/" + convert.toString($f);
                def want as bytes init hexAt($v, $at + "/request");
                def tag as int init binary.readUint("be", $want, 2, 2);
                def seq as int init binary.readUint("be", $want, 4, 2);
                def got as bytes init buildFrame(
                    $tag,
                    $seq,
                    hexAt($v, $at + "/requestBody"),
                    $encRand);
                testing.assertEqual(encoding.toText("hex", $got), encoding.toText("hex", $want));
                $built = $built + 1;
            }
        }
    }
    # 8 exchanges on the plaintext DTU, 7 on the encrypted one
    testing.assertEqual($built, 15);
}

func testRepliesReadBackToTheirBodies() {
    def v as json.Value init vectors();
    def read as int init 0;
    for (def scenario in ["plain", "encrypted"]) {
        def encRand as bytes init encRandOf($v, $scenario);
        for (def s in 0..json.length($v, "/" + $scenario)) {
            def steps as string init "/" + $scenario + "/" + convert.toString($s) + "/frames";
            for (def f in 0..json.length($v, $steps)) {
                def at as string init $steps + "/" + convert.toString($f);
                def raw as bytes init hexAt($v, $at + "/reply");
                testing.assertEqual(frameSize($raw[0..HEADER_SIZE], $encRand), len($raw));
                def fr as Frame init readFrame($raw, $encRand);
                testing.assertEqual($fr.tag, binary.readUint("be", $raw, 2, 2));
                testing.assertEqual($fr.seq, binary.readUint("be", $raw, 4, 2));
                testing.assertEqual(
                    encoding.toText("hex", $fr.body),
                    json.asString($v, $at + "/replyBody"));
                $read = $read + 1;
            }
        }
    }
    testing.assertEqual($read, 15);
}

func testDamagedRepliesAreRefusedWhereTheyBreak() {
    def v as json.Value init vectors();
    for (def scenario in ["rejectedPlain", "rejectedEncrypted"]) {
        def encRand as bytes init encRandOf($v, $scenario);
        # the frame the cases damage reads back
        readFrame(hexAt($v, "/" + $scenario + "/good"), $encRand);
        def cases as string init "/" + $scenario + "/cases";
        testing.assertTrue(json.length($v, $cases) >= 5);
        for (def i in 0..json.length($v, $cases)) {
            def at as string init $cases + "/" + convert.toString($i);
            def name as string init json.asString($v, $at + "/name");
            def stage as string init "accepted";
            try {
                readFrame(hexAt($v, $at + "/reply"), $encRand);
            } catch (e) {
                testing.assertEqual([$name, $e.kind], [$name, ERROR_KIND]);
                $stage = $e.stage;
            }
            testing.assertEqual(
                [$scenario, $name, $stage],
                [$scenario, $name, json.asString($v, $at + "/stage")]);
        }
    }
}

func testTheLengthCountsTheGcmTagOnlyWhenEncrypted() {
    def v as json.Value init vectors();
    def encRand as bytes init encRandOf($v, "encrypted");
    def none as bytes init encoding.fromText("hex", "");
    def body as bytes init encoding.encode("utf-8", "abc");
    def sealed as bytes init buildFrame(0xA311, 9, $body, $encRand);
    testing.assertEqual(len($sealed), HEADER_SIZE + 3 + GCM_TAG_SIZE);
    testing.assertEqual(binary.readUint("be", $sealed, 8, 2), HEADER_SIZE + 3);
    testing.assertEqual(frameSize($sealed, $encRand), len($sealed));
    # app info stays plaintext on an encrypted DTU
    def info as bytes init buildFrame(0xA301, 9, $body, $encRand);
    testing.assertEqual(len($info), HEADER_SIZE + 3);
    testing.assertEqual(readFrame($info, $encRand).body, $body);
    # and a plaintext DTU never encrypts
    testing.assertEqual(len(buildFrame(0xA311, 9, $body, $none)), HEADER_SIZE + 3);
}

/**
 * The stage of the `HoymilesError` a call to `buildFrame` throws.
 *
 * @param tag {int} the tag
 * @param seq {int} the sequence
 * @param body {bytes} the body
 * @param encRand {bytes} the enc_rand
 * @return {string} the stage, or `"built"` when it did not throw
 */
func buildStage(tag as int, seq as int, body as bytes, encRand as bytes) as string {
    try {
        buildFrame($tag, $seq, $body, $encRand);
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        return $e.stage;
    }
    return "built";
}

func testBuildRefusesWhatAHeaderCannotHold() {
    def none as bytes init encoding.fromText("hex", "");
    def body as bytes init encoding.encode("utf-8", "x");
    testing.assertEqual(buildStage(0x10000, 1, $body, $none), "input");
    testing.assertEqual(buildStage(-1, 1, $body, $none), "input");
    testing.assertEqual(buildStage(0xA311, 0x10000, $body, $none), "input");
    testing.assertEqual(buildStage(0xA311, 1, $body, encoding.fromText("hex", "0011")), "input");
    def big as bytes init encoding.encode(
        "utf-8",
        strings.replicate("x", MAX_U16 - HEADER_SIZE + 1));
    testing.assertEqual(buildStage(0xA311, 1, $big, $none), "input");
    def fits as bytes init encoding.encode("utf-8", strings.replicate("x", MAX_U16 - HEADER_SIZE));
    testing.assertEqual(buildStage(0xA311, 0xFFFF, $fits, $none), "built");
}

/**
 * The stage of the `HoymilesError` `frameSize` throws for a header.
 *
 * @param header {bytes} the header
 * @return {string} the stage, or `"read"` when it did not throw
 */
func sizeStage(header as bytes) as string {
    try {
        frameSize($header, encoding.fromText("hex", ""));
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        return $e.stage;
    }
    return "read";
}

func testAHeaderIsCheckedBeforeItsLengthIsUsed() {
    testing.assertEqual(sizeStage(encoding.fromText("hex", "484da211")), "frame");
    testing.assertEqual(sizeStage(encoding.fromText("hex", "484ea2110001abcd000a")), "frame");
    # a length below the header itself
    testing.assertEqual(sizeStage(encoding.fromText("hex", "484da2110001abcd0009")), "frame");
    testing.assertEqual(sizeStage(encoding.fromText("hex", "484da2110001ffff000a")), "read");
}
