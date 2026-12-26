# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The protobuf bodies against the golden vectors: every request body as
# hoymiles-wifi writes it, every reply read to what the library read, live data
# merged across packages the way the library merges it.

/**
 * A number of the library's decoded messages: proto3 JSON writes 64-bit
 * integers as strings and leaves zero values out.
 *
 * @param doc {json.Value} the vectors
 * @param ptr {string} the pointer
 * @return {int} the number, 0 when absent
 */
func numAt(doc as json.Value, ptr as string) as int {
    def t as string init json.typeOf($doc, $ptr);
    if ($t == "missing") {
        return 0;
    }
    if ($t == "string") {
        return convert.toInt(json.asString($doc, $ptr));
    }
    return json.asInt($doc, $ptr);
}

/**
 * The pointer to a step of a scenario, by its name.
 *
 * @param doc {json.Value} the vectors
 * @param scenario {string} `plain` or `encrypted`
 * @param name {string} the step
 * @return {string} the step's pointer
 */
func stepAt(doc as json.Value, scenario as string, name as string) as string {
    for (def i in 0..json.length($doc, "/" + $scenario)) {
        def at as string init "/" + $scenario + "/" + convert.toString($i);
        if (json.asString($doc, $at + "/name") == $name) {
            return $at;
        }
    }
    testing.assertEqual($name, "a step of " + $scenario);
    return "";
}

/**
 * The stage of the `HoymilesError` that decoding a live-data body throws, or
 * the kind of any other error.
 *
 * @param body {bytes} the body
 * @return {string} the stage, `"limit"`, or `"read"` when it did not throw
 */
func realDataStage(body as bytes) as string {
    try {
        def first as list of protobuf.Field init realDataPackage($body);
        packageCount($first);
        realDataOf(mergePackages([$first]));
    } catch (e) {
        if ($e.kind == ERROR_KIND) {
            return $e.stage;
        }
        return $e.kind;
    }
    return "read";
}

func testRequestBodiesMatchTheLibrary() {
    def v as json.Value init vectors();
    def now as int init json.asInt($v, "/clock/unix");
    def local as string init json.asString($v, "/clock/local");
    for (def scenario in ["plain", "encrypted"]) {
        def info as string init stepAt($v, $scenario, "appInfo") + "/frames/0/requestBody";
        testing.assertEqual(
            encoding.toText("hex", appInfoBody($now, $local)),
            json.asString($v, $info));
        def live as string init stepAt($v, $scenario, "realData") + "/frames/";
        for (def p in 0..2) {
            testing.assertEqual(
                encoding.toText("hex", realDataBody($now, $local, $p)),
                json.asString($v, $live + convert.toString($p) + "/requestBody"));
        }
    }
    def hb as string init stepAt($v, "plain", "heartbeat") + "/frames/0/requestBody";
    testing.assertEqual(
        encoding.toText("hex", heartbeatBody($now, $local)),
        json.asString($v, $hb));
}

func testAppInfoReadsAsTheLibraryReadsIt() {
    def v as json.Value init vectors();
    for (def scenario in ["plain", "encrypted"]) {
        def at as string init stepAt($v, $scenario, "appInfo") + "/frames/0";
        def info as AppInfo init appInfoOf(hexAt($v, $at + "/replyBody"));
        def f as string init $at + "/replyFields";
        testing.assertEqual($info.dtuSerial, json.asString($v, $f + "/dtu_serial_number"));
        testing.assertEqual($info.timestamp, numAt($v, $f + "/timestamp"));
        testing.assertEqual($info.dtuSwVersion, numAt($v, $f + "/dtu_info/dtu_sw_version"));
        testing.assertEqual($info.dtuHwVersion, numAt($v, $f + "/dtu_info/dtu_hw_version"));
        testing.assertEqual($info.encrypted, $scenario == "encrypted");
        testing.assertEqual($info.encRand, encRandOf($v, $scenario));
        testing.assertEqual(len($info.inverters), json.length($v, $f + "/pv_info"));
        def pv as InverterInfo init $info.inverters[0];
        testing.assertEqual($pv.serial, json.asString($v, "/identities/inverterSerial"));
        testing.assertEqual($pv.swVersion, numAt($v, $f + "/pv_info/0/pv_sw_version"));
        testing.assertEqual($pv.hwVersion, numAt($v, $f + "/pv_info/0/pv_hw_version"));
        testing.assertEqual($pv.hwPartNumber, numAt($v, $f + "/pv_info/0/pv_hw_part_number"));
    }
}

func testHeartbeatReadsAsTheLibraryReadsIt() {
    def v as json.Value init vectors();
    def at as string init stepAt($v, "plain", "heartbeat") + "/frames/0";
    def hb as Heartbeat init heartbeatOf(hexAt($v, $at + "/replyBody"));
    testing.assertEqual($hb.dtuSerial, json.asString($v, $at + "/replyFields/dtu_serial_number"));
    testing.assertEqual($hb.time, numAt($v, $at + "/replyFields/time"));
    testing.assertEqual($hb.csq, numAt($v, $at + "/replyFields/csq"));
    testing.assertEqual($hb.deviceSerial, "");
}

func testLiveDataMergesAsTheLibraryMerges() {
    def v as json.Value init vectors();
    for (def scenario in ["plain", "encrypted"]) {
        def at as string init stepAt($v, $scenario, "realData");
        def first as list of protobuf.Field init realDataPackage(hexAt(
            $v,
            $at + "/frames/0/replyBody"));
        def count as int init packageCount($first);
        testing.assertEqual($count, numAt($v, $at + "/result/ap"));
        def packages as list of list of protobuf.Field init [$first];
        for (def p in 1..$count) {
            $packages[] = realDataPackage(hexAt(
                $v,
                $at + "/frames/" + convert.toString($p) + "/replyBody"));
        }
        def merged as list of protobuf.Field init mergePackages($packages);
        # a singular field takes the later package's value: cp ends at the last
        testing.assertEqual(intOf(0xA211, $merged, 4), numAt($v, $at + "/result/cp"));
        def r as RealData init realDataOf($merged);
        def res as string init $at + "/result";
        testing.assertEqual($r.dtuSerial, json.asString($v, $res + "/device_serial_number"));
        testing.assertEqual($r.timestamp, numAt($v, $res + "/timestamp"));
        testing.assertEqual($r.firmware, numAt($v, $res + "/firmware_version"));
        testing.assertEqual($r.powerW, scaled(numAt($v, $res + "/dtu_power"), 10));
        testing.assertEqual($r.dailyEnergyWh, numAt($v, $res + "/dtu_daily_energy"));
        testing.assertEqual(len($r.ports), json.length($v, $res + "/pv_data"));
        for (def i in 0..len($r.ports)) {
            def pv as string init $res + "/pv_data/" + convert.toString($i);
            def port as PvPort init $r.ports[$i];
            testing.assertEqual($port.serial, serialText(numAt($v, $pv + "/serial_number")));
            testing.assertEqual($port.port, numAt($v, $pv + "/port_number"));
            testing.assertEqual($port.voltageV, scaled(numAt($v, $pv + "/voltage"), 10));
            testing.assertEqual($port.currentA, scaled(numAt($v, $pv + "/current"), 100));
            testing.assertEqual($port.powerW, scaled(numAt($v, $pv + "/power"), 10));
            testing.assertEqual($port.energyTotalWh, numAt($v, $pv + "/energy_total"));
            testing.assertEqual($port.energyDailyWh, numAt($v, $pv + "/energy_daily"));
            testing.assertEqual($port.errorCode, numAt($v, $pv + "/error_code"));
        }
        testing.assertEqual(len($r.inverters), json.length($v, $res + "/sgs_data"));
        def inv as Inverter init $r.inverters[0];
        def s as string init $res + "/sgs_data/0";
        testing.assertEqual($inv.serial, json.asString($v, "/identities/inverterSerial"));
        testing.assertEqual($inv.voltageV, scaled(numAt($v, $s + "/voltage"), 10));
        testing.assertEqual($inv.frequencyHz, scaled(numAt($v, $s + "/frequency"), 100));
        testing.assertEqual($inv.activePowerW, scaled(numAt($v, $s + "/active_power"), 10));
        testing.assertEqual($inv.reactivePowerVar, scaled(numAt($v, $s + "/reactive_power"), 10));
        testing.assertEqual($inv.currentA, scaled(numAt($v, $s + "/current"), 100));
        testing.assertEqual($inv.powerFactor, scaled(numAt($v, $s + "/power_factor"), 1000));
        testing.assertEqual($inv.temperatureC, scaled(numAt($v, $s + "/temperature"), 10));
        testing.assertEqual($inv.linkStatus, numAt($v, $s + "/link_status"));
        testing.assertEqual($inv.powerLimitPct, scaled(numAt($v, $s + "/power_limit"), 10));
    }
}

func testTheScalesGiveUnits() {
    def v as json.Value init vectors();
    def at as string init stepAt($v, "plain", "realData");
    def first as list of protobuf.Field init
        realDataPackage(hexAt($v, $at + "/frames/0/replyBody"));
    def second as list of protobuf.Field init realDataPackage(hexAt(
        $v,
        $at + "/frames/1/replyBody"));
    def r as RealData init realDataOf(mergePackages([$first, $second]));
    testing.assertEqual($r.powerW, 543.2);
    testing.assertEqual(
        [$r.ports[0].voltageV, $r.ports[0].currentA, $r.ports[0].powerW],
        [34.5, 8.12, 280.1]);
    testing.assertEqual([$r.ports[1].port, $r.ports[1].energyDailyWh], [2, 930]);
    testing.assertEqual([$r.inverters[0].frequencyHz, $r.inverters[0].powerFactor], [50.0, 0.998]);
    testing.assertEqual($r.inverters[0].reactivePowerVar, -1.2);
}

func testUnknownFieldsAreIgnored() {
    def body as bytes init protobuf.encode([
        protobuf.stringField(1, "4143A0000001"),
        protobuf.varintField(99, 7),
        protobuf.stringField(100, "a field from newer firmware")
    ]);
    testing.assertEqual(realDataStage($body), "read");
    testing.assertEqual(
        heartbeatOf(protobuf.encode([
            protobuf.varintField(2, 5),
            protobuf.varintField(77, 1)
        ])).time,
        5);
}

func testABodyThatIsNotTheMessageIsADecodeError() {
    # not protobuf at all: a truncated length-delimited field
    testing.assertEqual(realDataStage(encoding.fromText("hex", "0a05ab")), "decode");
    # the right field number with the wrong wire type
    testing.assertEqual(realDataStage(protobuf.encode([protobuf.varintField(1, 5)])), "decode");
    testing.assertEqual(realDataStage(protobuf.encode([protobuf.varintField(11, 5)])), "decode");
    # an empty reply
    testing.assertEqual(realDataStage(encoding.fromText("hex", "")), "decode");
    # a power past what an int holds
    testing.assertEqual(realDataStage(protobuf.encode([protobuf.varintField(12, -1)])), "decode");
    # a serial number that is not UTF-8
    testing.assertEqual(
        realDataStage(protobuf.encode([protobuf.bytesField(1, encoding.fromText("hex", "ff"))])),
        "decode");
}

func testTooManyPackagesIsALimit() {
    def at as bytes init protobuf.encode([protobuf.varintField(3, MAX_PACKAGES)]);
    testing.assertEqual(realDataStage($at), "read");
    def over as bytes init protobuf.encode([protobuf.varintField(3, MAX_PACKAGES + 1)]);
    testing.assertEqual(realDataStage($over), "limit");
    testing.assertEqual(
        packageCount(protobuf.decode(protobuf.encode([protobuf.varintField(1, 1)]))),
        1);
}

func testAnEncryptedDtuMustGiveItsKeySource() {
    def dtuInfo as protobuf.Field init protobuf.messageField(
        8,
        [protobuf.varintField(24, 1 << ENCRYPTED_BIT)]);
    def stage as string init "read";
    try {
        appInfoOf(protobuf.encode([protobuf.stringField(1, "4143A0000001"), $dtuInfo]));
    } catch (e) {
        $stage = $e.stage;
    }
    testing.assertEqual($stage, "decode");
    def plain as AppInfo init appInfoOf(protobuf.encode([
        protobuf.stringField(1, "4143A0000001"),
        protobuf.messageField(8, [protobuf.varintField(24, 0x108)])
    ]));
    testing.assertFalse($plain.encrypted);
    testing.assertEqual(len($plain.encRand), 0);
}

func testPerformanceModeMatchesTheLibrary() {
    def v as json.Value init vectors();
    def now as int init json.asInt($v, "/clock/unix");
    for (def scenario in ["plain", "encrypted"]) {
        def at as string init stepAt($v, $scenario, "performanceMode") + "/frames/0";
        testing.assertEqual(
            encoding.toText("hex", commandBody($now, ACTION_PERFORMANCE_MODE)),
            json.asString($v, $at + "/requestBody"));
        def ack as CommandAck init commandAckOf(
            hexAt($v, $at + "/replyBody"),
            ACTION_PERFORMANCE_MODE);
        testing.assertEqual($ack.dtuSerial, json.asString($v, $at + "/replyFields/dtu_sn"));
        testing.assertEqual($ack.time, numAt($v, $at + "/replyFields/time"));
        testing.assertEqual($ack.action, ACTION_PERFORMANCE_MODE);
        testing.assertEqual($ack.tid, numAt($v, $at + "/replyFields/tid"));
    }
}

func testACommandErrorIsRefused() {
    def body as bytes init protobuf.encode([
        protobuf.stringField(1, "4143A0000001"),
        protobuf.varintField(3, ACTION_PERFORMANCE_MODE),
        protobuf.varintField(5, 3)
    ]);
    def stage as string init "accepted";
    def code as int init 0;
    try {
        commandAckOf($body, ACTION_PERFORMANCE_MODE);
    } catch (e) {
        $stage = $e.stage;
        $code = $e.errCode;
    }
    testing.assertEqual([$stage, $code], ["refused", 3]);
    # an acknowledgement of another action is not this command's
    def other as bytes init protobuf.encode([protobuf.varintField(3, 8)]);
    $stage = "accepted";
    try {
        commandAckOf($other, ACTION_PERFORMANCE_MODE);
    } catch (e) {
        $stage = $e.stage;
    }
    testing.assertEqual($stage, "decode");
}

# A package full of small fields merges in one pass, not one pass per field.
func testMergeOfAFullPackageIsLinear() {
    def big as list of protobuf.Field init [];
    for (def i in 0..5000) {
        $big[] = protobuf.varintField(6, $i);
        $big[] = protobuf.varintField(2, $i);
    }
    def started as time.Time init time.now();
    def m as list of protobuf.Field init mergePackages([$big, [protobuf.varintField(2, 7)]]);
    testing.assertTrue(time.milliseconds(time.sub(time.now(), $started)) < 1000);
    testing.assertEqual(len($m), 5001);
    testing.assertEqual($m[5000].value, 7);
}
