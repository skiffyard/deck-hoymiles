# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

/**
 * White-box tests for the hoymiles deck: jennifer test src/hoymiles_test.j
 *
 * One overlay per topic, spliced in the order `hoymiles.j` splices the topics,
 * after the golden vectors they share (`topics/fixtures/vectors_test.j`, made
 * by hoymiles-wifi 0.7.4; see `tools/vectors/`).
 */
use encoding;
use json;
use lists;
use math;
use net;
use protobuf;
use strings;
use task;
use testing;
use time;

include "topics/fixtures/vectors_test.j";

/**
 * Bytes from a hex string of the vectors.
 *
 * @param doc {json.Value} the vectors
 * @param ptr {string} a pointer to a hex string
 * @return {bytes} the bytes
 */
func hexAt(doc as json.Value, ptr as string) as bytes {
    return encoding.fromText("hex", json.asString($doc, $ptr));
}

/**
 * The `enc_rand` of a scenario: the vectors' for `encrypted`, none for
 * `plain`.
 *
 * @param doc {json.Value} the vectors
 * @param scenario {string} `plain` or `encrypted`
 * @return {bytes} 16 bytes, or empty
 */
func encRandOf(doc as json.Value, scenario as string) as bytes {
    if ($scenario == "encrypted" or $scenario == "rejectedEncrypted") {
        return hexAt($doc, "/identities/encRand");
    }
    return encoding.fromText("hex", "");
}

func testTheErrorStruct() {
    try {
        fail("input", 0xA311, "a test");
        testing.assertEqual("fail returned", "fail threw");
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        testing.assertEqual($e.message, "hoymiles: a test");
        testing.assertEqual($e.command, 0xA311);
        testing.assertEqual($e.stage, "input");
    }
    testing.assertEqual(tagText(0xA311), "0xa311");
    testing.assertEqual(tagText(0x305), "0x0305");
}

include "topics/frame_test.j";
include "topics/crypt_test.j";
include "topics/messages_test.j";
include "topics/client_test.j";
