# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The client against a fake DTU on the loopback interface: it reads each
# request as a DTU would, records it, and answers with a scripted reply.

/** A short gap between requests, so the tests do not wait two seconds each. */
def const TEST_GAP_MS as int init 60;

/**
 * A request the fake DTU received.
 *
 * @field tag {int} its command tag
 * @field seq {int} its sequence number
 * @field body {bytes} its plaintext body
 * @field atMs {int} when its connection was accepted, Unix milliseconds
 */
def struct Seen {
    tag as int,
    seq as int,
    body as bytes,
    atMs as int
};

/**
 * What the fake DTU does with one request.
 *
 * @field mode {string} `"reply"`, `"stall"` (read the request, never answer),
 *   or `"truncate"` (send half the reply, then close)
 * @field tag {int} the reply's tag; 0 for the request's tag less 0x100
 * @field body {bytes} the reply's plaintext body
 */
def struct Script {
    mode as string,
    tag as int,
    body as bytes
};

/**
 * A running fake DTU.
 *
 * @field listener {net.Listener} its socket
 * @field port {int} its port
 * @field task {task of list of Seen} the task serving it
 */
def struct Fake {
    listener as net.Listener,
    port as int,
    task as task of list of Seen
};

/**
 * A scripted reply.
 *
 * @param body {bytes} the reply's plaintext body
 * @return {Script} the step
 */
func answer(body as bytes) as Script {
    return Script{mode: "reply", tag: 0, body: $body};
}

/**
 * Serve one scripted step per connection.
 *
 * @param l {net.Listener} the socket
 * @param readKey {bytes} the `enc_rand` the requests are read with
 * @param replyKey {bytes} the `enc_rand` the replies are sealed with
 * @param steps {list of Script} the script
 * @return {list of Seen} the requests, in order
 */
func serveFake(
    l as net.Listener,
    readKey as bytes,
    replyKey as bytes,
    steps as list of Script) as list of Seen {
    def seen as list of Seen init [];
    for (def s in $steps) {
        def conn as net.Conn init net.accept($l);
        def at as int init time.unixMilliseconds(time.now());
        net.setReadDeadline($conn, 5000);
        def header as bytes init net.readN($conn, HEADER_SIZE);
        def raw as bytes init binary.join([
            $header,
            net.readN($conn, frameSize($header, $readKey) - HEADER_SIZE)
        ]);
        def fr as Frame init readFrame($raw, $readKey);
        $seen[] = Seen{tag: $fr.tag, seq: $fr.seq, body: $fr.body, atMs: $at};
        def tag as int init $s.tag;
        if ($tag == 0) {
            $tag = replyTagOf($fr.tag);
        }
        def reply as bytes init buildFrame($tag, $fr.seq, $s.body, $replyKey);
        if ($s.mode == "reply") {
            net.writeBytes($conn, $reply);
        } elseif ($s.mode == "truncate") {
            net.writeBytes($conn, $reply[0..len($reply) // 2]);
        } else {
            # stall: wait for the client to give up and close
            net.setReadDeadline($conn, 5000);
            net.readBytes($conn, 1);
        }
        net.close($conn);
    }
    net.close($l);
    return $seen;
}

/**
 * Start a fake DTU.
 *
 * @param readKey {bytes} the `enc_rand` it reads requests with
 * @param replyKey {bytes} the `enc_rand` it seals replies with
 * @param steps {list of Script} what it does with each request
 * @return {Fake} the running fake
 */
func fakeDtu(readKey as bytes, replyKey as bytes, steps as list of Script) as Fake {
    def l as net.Listener init net.listen("127.0.0.1:0");
    def address as string init net.address($l);
    def port as int init convert.toInt($address[strings.lastIndexOf($address, ":") + 1..]);
    def t as task of list of Seen init spawn {
        return serveFake($l, $readKey, $replyKey, $steps);
    };
    return Fake{listener: $l, port: $port, task: $t};
}

/**
 * A DTU on the fake, with the short test gap.
 *
 * @param f {Fake} the fake
 * @param encRand {bytes} the client's `enc_rand`
 * @return {Dtu} the DTU
 */
func dtuOn(f as Fake, encRand as bytes) as Dtu {
    def o as Options init withEncryption(
        withTimeout(withPort(options("127.0.0.1"), $f.port), 3000),
        $encRand);
    return openPaced($o, TEST_GAP_MS, 0);
}

/**
 * The reply bodies of a step of the vectors.
 *
 * @param v {json.Value} the vectors
 * @param scenario {string} `plain` or `encrypted`
 * @param name {string} the step
 * @return {list of Script} one scripted reply per frame of the step
 */
func repliesOf(v as json.Value, scenario as string, name as string) as list of Script {
    def at as string init stepAt($v, $scenario, $name) + "/frames";
    def out as list of Script init [];
    for (def i in 0..json.length($v, $at)) {
        $out[] = answer(hexAt($v, $at + "/" + convert.toString($i) + "/replyBody"));
    }
    return $out;
}

/**
 * The kind of the error a heartbeat on a DTU throws, and its stage when it is
 * the deck's own.
 *
 * @param d {Dtu} the DTU
 * @return {string} `kind` or `kind/stage`; `"answered"` when it did not throw
 */
func heartbeatFailure(d as Dtu) as string {
    try {
        heartbeat($d);
    } catch (e) {
        if ($e.kind == ERROR_KIND) {
            return $e.kind + "/" + $e.stage;
        }
        return $e.kind;
    }
    return "answered";
}

func testLiveDataFromAFakeDtu() {
    def v as json.Value init vectors();
    for (def scenario in ["plain", "encrypted"]) {
        def key as bytes init encRandOf($v, $scenario);
        def f as Fake init fakeDtu($key, $key, repliesOf($v, $scenario, "realData"));
        def r as RealData init realData(dtuOn($f, $key));
        def seen as list of Seen init task.wait($f.task);
        testing.assertEqual(len($seen), 2);
        testing.assertEqual([$seen[0].tag, $seen[1].tag], [TAG_REAL_DATA, TAG_REAL_DATA]);
        testing.assertEqual([$seen[0].seq, $seen[1].seq], [1, 2]);
        # the second request asks for package 1
        testing.assertEqual(intOf(0, protobuf.decode($seen[0].body), 2), 0);
        testing.assertEqual(intOf(0, protobuf.decode($seen[1].body), 2), 1);
        testing.assertEqual(intOf(0, protobuf.decode($seen[1].body), 4), REQUEST_OFFSET);
        testing.assertEqual($r.powerW, 543.2);
        testing.assertEqual(len($r.ports), 2);
        testing.assertEqual($r.ports[1].powerW, 268.7);
        testing.assertTrue($seen[1].atMs - $seen[0].atMs >= TEST_GAP_MS);
    }
}

func testOpenAutoLearnsTheKeyAndTheClock() {
    def v as json.Value init vectors();
    def key as bytes init encRandOf($v, "encrypted");
    def script as list of Script init repliesOf($v, "encrypted", "appInfo");
    for (def r in repliesOf($v, "encrypted", "realData")) {
        $script[] = $r;
    }
    # the client starts without the key: app info is plaintext, then the
    # live data requests are encrypted with the key it learnt
    def f as Fake init fakeDtu($key, $key, $script);
    def d as Dtu init openAuto(withTimeout(withPort(options("127.0.0.1"), $f.port), 3000));
    testing.assertEqual($d.opts.encRand, $key);
    $d.gapMs = TEST_GAP_MS;
    def r as RealData init realData($d);
    def seen as list of Seen init task.wait($f.task);
    testing.assertEqual(
        [$seen[0].tag, $seen[1].tag, $seen[2].tag],
        [TAG_APP_INFO, TAG_REAL_DATA, TAG_REAL_DATA]);
    # the sequence starts anywhere and runs on, in 16 bits
    testing.assertEqual($seen[1].seq, ($seen[0].seq + 1) & MAX_U16);
    testing.assertEqual($seen[2].seq, ($seen[0].seq + 2) & MAX_U16);
    # app info goes out with the host clock, live data with the DTU's
    def dtuClock as int init json.asInt(
        $v,
        stepAt($v, "encrypted", "appInfo") + "/frames/0/replyFields/timestamp");
    def sent as int init intOf(0, protobuf.decode($seen[1].body), 5);
    testing.assertTrue(math.abs($sent - $dtuClock) <= 3);
    testing.assertEqual($r.dtuSerial, json.asString($v, "/identities/dtuSerial"));
}

func testAppInfoAndHeartbeat() {
    def v as json.Value init vectors();
    def none as bytes init encRandOf($v, "plain");
    def script as list of Script init repliesOf($v, "plain", "appInfo");
    $script[] = repliesOf($v, "plain", "heartbeat")[0];
    def f as Fake init fakeDtu($none, $none, $script);
    def d as Dtu init dtuOn($f, $none);
    def info as AppInfo init appInfo($d);
    def hb as Heartbeat init heartbeat($d);
    def seen as list of Seen init task.wait($f.task);
    testing.assertFalse($info.encrypted);
    testing.assertEqual(len($info.inverters), 1);
    testing.assertEqual($hb.dtuSerial, json.asString($v, "/identities/dtuSerial"));
    testing.assertEqual([$seen[0].tag, $seen[1].tag], [TAG_APP_INFO, TAG_HEARTBEAT]);
}

func testCopiesShareTheSequenceAndThePacing() {
    def none as bytes init encoding.fromText("hex", "");
    def hb as bytes init protobuf.encode([protobuf.varintField(2, 7)]);
    def f as Fake init fakeDtu($none, $none, [answer($hb), answer($hb), answer($hb), answer($hb)]);
    def d as Dtu init dtuOn($f, $none);
    def copy as Dtu init $d;
    heartbeat($d);
    heartbeat($copy);
    # two tasks at once take turns
    def a as task of Heartbeat init spawn {
        return heartbeat($d);
    };
    def b as task of Heartbeat init spawn {
        return heartbeat($copy);
    };
    task.wait($a);
    task.wait($b);
    def seen as list of Seen init task.wait($f.task);
    def seqs as list of int init [];
    for (def s in $seen) {
        $seqs[] = $s.seq;
    }
    testing.assertEqual(lists.sort($seqs), [1, 2, 3, 4]);
    for (def i in 1..len($seen)) {
        testing.assertTrue($seen[$i].atMs - $seen[$i - 1].atMs >= TEST_GAP_MS);
    }
}

func testAStallIsATimeout() {
    def none as bytes init encoding.fromText("hex", "");
    def f as Fake init fakeDtu($none, $none, [Script{mode: "stall", tag: 0, body: $none}]);
    def d as Dtu init dtuOn($f, $none);
    $d.opts.timeoutMs = 200;
    testing.assertEqual(heartbeatFailure($d), "timeout");
    task.wait($f.task);
}

func testAReplyCutShortIsClosed() {
    def none as bytes init encoding.fromText("hex", "");
    def hb as bytes init protobuf.encode([
        protobuf.varintField(2, 7),
        protobuf.stringField(4, "4143A0000001")
    ]);
    def f as Fake init fakeDtu($none, $none, [Script{mode: "truncate", tag: 0, body: $hb}]);
    testing.assertEqual(heartbeatFailure(dtuOn($f, $none)), "closed");
    task.wait($f.task);
}

func testAnUnreachableDtuIsANetError() {
    def l as net.Listener init net.listen("127.0.0.1:0");
    def address as string init net.address($l);
    net.close($l);
    def o as Options init withPort(
        options("127.0.0.1"),
        convert.toInt($address[strings.lastIndexOf($address, ":") + 1..]));
    def d as Dtu init openPaced($o, TEST_GAP_MS, 0);
    try {
        heartbeat($d);
        testing.assertEqual("answered", "refused");
    } catch (e) {
        testing.assertEqual($e.kind, "net");
        testing.assertEqual($e.reason, "refused");
    }
}

func testAnotherKeyIsADecryptError() {
    def v as json.Value init vectors();
    def key as bytes init encRandOf($v, "encrypted");
    def other as bytes init encoding.fromText("hex", "ffeeddccbbaa99887766554433221100");
    def f as Fake init fakeDtu($key, $other, repliesOf($v, "encrypted", "realData"));
    def stage as string init "read";
    try {
        realData(dtuOn($f, $key));
    } catch (e) {
        $stage = $e.stage;
    }
    testing.assertEqual($stage, "decrypt");
    net.close($f.listener);
    task.cancel($f.task);
    task.discard($f.task);
}

func testAReplyWithAnotherTagIsRefused() {
    def none as bytes init encoding.fromText("hex", "");
    def hb as bytes init protobuf.encode([protobuf.varintField(2, 7)]);
    def f as Fake init fakeDtu($none, $none, [Script{mode: "reply", tag: 0xA211, body: $hb}]);
    testing.assertEqual(heartbeatFailure(dtuOn($f, $none)), "hoymiles/frame");
    task.wait($f.task);
}

/**
 * The stage of the `HoymilesError` an options builder throws.
 *
 * @param which {string} which builder to call wrongly
 * @return {string} the stage
 */
func optionsStage(which as string) as string {
    try {
        def o as Options init options("dtu.lan");
        match ($which) {
            when "host" { options("  "); }
            when "port" { withPort($o, 0); }
            when "bigPort" { withPort($o, 65536); }
            when "timeout" { withTimeout($o, -1); }
            when "key" { withEncryption($o, encoding.fromText("hex", "0011")); }
            else { return "unknown"; }
        }
    } catch (e) {
        return $e.stage;
    }
    return "accepted";
}

func testOptionsRefuseBadInput() {
    for (def which in ["host", "port", "bigPort", "timeout", "key"]) {
        testing.assertEqual([$which, optionsStage($which)], [$which, "input"]);
    }
    def o as Options init withClockOffset(withTimeout(options(" dtu.lan "), 0), -40);
    testing.assertEqual(
        [$o.host, $o.port, $o.timeoutMs, $o.clockOffset],
        ["dtu.lan", PORT, TIMEOUT_MS, -40]);
    testing.assertEqual(open($o).gapMs, MIN_GAP_MS);
}

/**
 * What `open` makes of hand-built options.
 *
 * @param o {Options} the options
 * @return {string} the stage of its `HoymilesError`, `"opened"` without one
 */
func openStage(o as Options) as string {
    try {
        open($o);
    } catch (e) {
        return $e.kind + "/" + $e.stage;
    }
    return "opened";
}

func testOpenChecksHandBuiltOptions() {
    def good as Options init options("dtu.lan");
    $good.timeoutMs = 0;
    testing.assertEqual(open($good).opts.timeoutMs, TIMEOUT_MS);
    def bad as list of Options init [$good, $good, $good, $good, $good];
    $bad[0].host = "";
    $bad[1].port = 0;
    $bad[2].port = 65536;
    $bad[3].timeoutMs = -1;
    $bad[4].encRand = encoding.fromText("hex", "0011");
    for (def o in $bad) {
        testing.assertEqual(openStage($o), "hoymiles/input");
    }
}

func testEachOpenStartsItsSequenceAtRandom() {
    def starts as map of string to bool init {};
    for (def i in 0..20) {
        def d as Dtu init open(options("dtu.lan"));
        def p as Pacing init channel.recv($d.pacing);
        testing.assertTrue($p.sequence >= 0 and $p.sequence <= MAX_U16);
        $starts[convert.toString($p.sequence)] = true;
    }
    testing.assertTrue(len($starts) > 1);
}

func testTheSequenceWrapsIn16Bits() {
    def none as bytes init encoding.fromText("hex", "");
    def hb as bytes init protobuf.encode([protobuf.varintField(2, 7)]);
    def f as Fake init fakeDtu($none, $none, [answer($hb)]);
    heartbeat(openPaced(withPort(options("127.0.0.1"), $f.port), TEST_GAP_MS, MAX_U16));
    testing.assertEqual(task.wait($f.task)[0].seq, 0);
}

func testAppInfoWithoutAClockKeepsTheOffset() {
    def d as Dtu init open(withClockOffset(options("dtu.lan"), -40));
    def info as AppInfo;
    testing.assertEqual(tuned($d, $info, 1000).opts.clockOffset, -40);
    $info.timestamp = 1007;
    testing.assertEqual(tuned($d, $info, 1000).opts.clockOffset, 7);
}

func testAddressesAndTags() {
    testing.assertEqual(dialAddress(options("192.168.1.20")), "192.168.1.20:10081");
    testing.assertEqual(dialAddress(withPort(options("fe80::1"), 81)), "[fe80::1]:81");
    testing.assertEqual(dialAddress(options("[fe80::1]")), "[fe80::1]:10081");
    testing.assertEqual(replyTagOf(0xA311), 0xA211);
    testing.assertEqual(replyTagOf(0x2305), 0x2205);
    def t as time.Time init time.parse("2025-12-14 08:13:20", "%Y-%m-%d %H:%M:%S");
    testing.assertEqual(localText($t), "2025-12-14 08:13:20");
}

func testPerformanceModeOnAnEncryptedDtu() {
    def v as json.Value init vectors();
    def key as bytes init encRandOf($v, "encrypted");
    def f as Fake init fakeDtu($key, $key, repliesOf($v, "encrypted", "performanceMode"));
    def ack as CommandAck init enablePerformanceMode(dtuOn($f, $key));
    def seen as list of Seen init task.wait($f.task);
    testing.assertEqual($seen[0].tag, TAG_COMMAND);
    testing.assertEqual(intOf(0, protobuf.decode($seen[0].body), 2), ACTION_PERFORMANCE_MODE);
    testing.assertEqual(intOf(0, protobuf.decode($seen[0].body), 4), 1);
    testing.assertEqual($ack.action, ACTION_PERFORMANCE_MODE);
}
