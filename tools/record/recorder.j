# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.30.0
# pragma-jennifer-capability: net

/**
 * Record a real DTU's frames for the hardware check, with the deck's own
 * frame and message code spliced in (a module may `include` the deck; a script
 * may not). `tools/record.j` runs it.
 *
 * Every exchange is read without trusting what the deck assumes: the 10-byte
 * header, the length it announces, then up to 16 bytes more if they come
 * within a short wait (a GCM tag), then anything that follows. So a reply the
 * deck thinks plaintext but the DTU encrypts (or the other way round) is
 * recorded as it is, not lost to a wrong read.
 * @module recorder
 * @license LGPL-3.0-only
 */
include "../../src/hoymiles.j";

/** How long to wait for bytes beyond the announced length, in milliseconds. */
def const TRAILING_WAIT_MS as int init 700;

/** The gap the recorder keeps between requests, a little over `MIN_GAP_MS`. */
def const RECORD_GAP_MS as int init 2500;

/** The most bytes read after the announced length. */
def const MAX_TRAILING as int init 65536;

/**
 * One exchange as it happened on the wire, and what the deck makes of it.
 *
 * @field step {string} what it was for
 * @field requestTag {int} the request's command tag
 * @field seq {int} the request's sequence number
 * @field requestSealed {bool} whether the request body was encrypted
 * @field request {string} the request frame, hex
 * @field requestBody {string} the request's plaintext body, hex
 * @field reply {string} every byte that came back, hex
 * @field error {string} what ended the exchange early (`kind: message`), or ""
 * @field elapsedMs {int} from connecting to the last byte, in milliseconds
 * @field replyTag {int} the reply header's tag; -1 without a header
 * @field tagAsExpected {bool} whether it is the request's high byte less one
 * @field seqEchoed {bool} whether the reply carries the request's sequence
 * @field lengthField {int} the reply header's length; -1 without a header
 * @field trailing {int} bytes after the announced length: 0 plaintext, 16 a
 *   GCM tag, anything else unexpected
 * @field crcOk {bool} whether the CRC over `[10..length]` matches
 * @field deckReads {string} `"ok"`, or the deck's error reading the frame
 * @field decoded {string} what the body decodes to, as the deck reads it
 */
export def struct Exchange {
    step as string,
    requestTag as int,
    seq as int,
    requestSealed as bool,
    request as string,
    requestBody as string,
    reply as string,
    error as string,
    elapsedMs as int,
    replyTag as int,
    tagAsExpected as bool,
    seqEchoed as bool,
    lengthField as int,
    trailing as int,
    crcOk as bool,
    deckReads as string,
    decoded as string
};

/**
 * A recording session: where the DTU is, what is known about it, what was
 * recorded.
 *
 * @field host {string} the DTU's address
 * @field port {int} its port
 * @field timeoutMs {int} the deadline for connecting and reading the header
 * @field seq {int} the last sequence number sent
 * @field encRand {bytes} the DTU's `enc_rand` once app info gave it
 * @field clockOffset {int} the DTU's clock minus the host's, seconds
 * @field exchanges {list of Exchange} what was recorded, in order
 */
export def struct Session {
    host as string,
    port as int,
    timeoutMs as int,
    seq as int,
    encRand as bytes,
    clockOffset as int,
    exchanges as list of Exchange
};

/**
 * A new session; nothing is sent yet.
 *
 * @param host {string} the DTU's address
 * @param port {int} its port
 * @param timeoutMs {int} the deadline for connecting and reading the header
 * @return {Session} the session
 */
export func session(host as string, port as int, timeoutMs as int) as Session {
    return Session{
        host: $host,
        port: $port,
        timeoutMs: $timeoutMs,
        seq: 0,
        encRand: encoding.fromText("hex", ""),
        clockOffset: 0,
        exchanges: []
    };
}

/**
 * Send one frame and read back whatever comes, without trusting the deck's
 * idea of the reply's size.
 *
 * @param s {Session} the session
 * @param frame {bytes} the request frame
 * @param x {Exchange} the record so far
 * @return {Exchange} the record with `reply`, `error` and `elapsedMs`
 */
func sendRaw(s as Session, frame as bytes, x as Exchange) as Exchange {
    def out as Exchange init $x;
    def got as list of bytes init [];
    def started as int init time.unixMilliseconds(time.now());
    def conn as net.Conn;
    def connected as bool init false;
    def trailingPhase as bool init false;
    try {
        $conn = net.connectWith(
            dialAddress(withPort(options($s.host), $s.port)),
            net.ConnectOptions{timeoutMs: $s.timeoutMs});
        $connected = true;
        net.setWriteDeadline($conn, $s.timeoutMs);
        net.writeBytes($conn, $frame);
        net.setReadDeadline($conn, $s.timeoutMs);
        def header as bytes init net.readN($conn, HEADER_SIZE);
        $got[] = $header;
        def length as int init binary.readUint("be", $header, 8, 2);
        if ($length > HEADER_SIZE) {
            $got[] = net.readN($conn, $length - HEADER_SIZE);
        }
        # anything more: a GCM tag, or bytes nobody expects
        $trailingPhase = true;
        net.setReadDeadline($conn, TRAILING_WAIT_MS);
        def extra as int init 0;
        while ($extra < MAX_TRAILING) {
            def more as bytes init net.readBytes($conn, 4096);
            if (len($more) == 0) {
                break;
            }
            $got[] = $more;
            $extra = $extra + len($more);
        }
    } catch (e) {
        # a timeout after the announced length only ends the trailing read
        if (not ($e.kind == "timeout" and $trailingPhase)) {
            $out.error = $e.kind + ": " + $e.message;
        }
    }
    if ($connected) {
        net.close($conn);
    }
    $out.elapsedMs = time.unixMilliseconds(time.now()) - $started;
    $out.reply = encoding.toText("hex", binary.join($got));
    return $out;
}

/**
 * Look at a recorded reply: header, tag, sequence, size, CRC, and whether the
 * deck reads it.
 *
 * @param s {Session} the session, for its `enc_rand`
 * @param x {Exchange} the record with its reply
 * @return {Exchange} the record with the analysis filled in
 */
func analyse(s as Session, x as Exchange) as Exchange {
    def out as Exchange init $x;
    def raw as bytes init encoding.fromText("hex", $x.reply);
    $out.replyTag = -1;
    $out.lengthField = -1;
    if (len($raw) < HEADER_SIZE) {
        $out.deckReads = "no header";
        return $out;
    }
    $out.replyTag = binary.readUint("be", $raw, 2, 2);
    $out.tagAsExpected = $out.replyTag == replyTagOf($x.requestTag);
    $out.seqEchoed = binary.readUint("be", $raw, 4, 2) == $x.seq;
    $out.lengthField = binary.readUint("be", $raw, 8, 2);
    $out.trailing = len($raw) - $out.lengthField;
    if ($out.lengthField <= len($raw) and $out.lengthField >= HEADER_SIZE) {
        $out.crcOk = crc16($raw[HEADER_SIZE..$out.lengthField]) == binary.readUint(
            "be",
            $raw,
            6,
            2);
    }
    $out.deckReads = "ok";
    try {
        readFrame($raw, $s.encRand);
    } catch (e) {
        $out.deckReads = $e.kind + ": " + $e.message;
    }
    return $out;
}

/**
 * The body of a recorded reply, as the deck reads it.
 *
 * @param s {Session} the session
 * @param x {Exchange} the record
 * @return {bytes} the plaintext body
 * @throws {HoymilesError} when the deck cannot read the frame
 */
func bodyOf(s as Session, x as Exchange) as bytes {
    return readFrame(encoding.fromText("hex", $x.reply), $s.encRand).body;
}

/**
 * A fresh record of a request about to go out.
 *
 * @param s {Session} the session, for its `enc_rand`
 * @param step {string} what it is for
 * @param tag {int} the request's command tag
 * @param seq {int} its sequence number
 * @param body {bytes} its plaintext body
 * @return {Exchange} the record, with the request frame and nothing back yet
 */
func newExchange(s as Session, step as string, tag as int, seq as int, body as bytes) as Exchange {
    return Exchange{
        step: $step,
        requestTag: $tag,
        seq: $seq,
        requestSealed: sealedTag($tag, $s.encRand),
        request: encoding.toText("hex", buildFrame($tag, $seq, $body, $s.encRand)),
        requestBody: encoding.toText("hex", $body),
        reply: "",
        error: "",
        elapsedMs: 0,
        replyTag: -1,
        tagAsExpected: false,
        seqEchoed: false,
        lengthField: -1,
        trailing: 0,
        crcOk: false,
        deckReads: "",
        decoded: ""
    };
}

/**
 * Send one request: build it under the next sequence number, keep the gap,
 * record and analyse the exchange.
 *
 * @param s {Session} the session
 * @param step {string} what it is for
 * @param tag {int} the request's command tag
 * @param seq {int} the sequence number to use; 0 for the next one
 * @param body {bytes} the plaintext body
 * @return {Session} the session with the exchange recorded
 */
func send(s as Session, step as string, tag as int, seq as int, body as bytes) as Session {
    def out as Session init $s;
    if (len($out.exchanges) > 0) {
        time.sleep(time.fromMilliseconds(RECORD_GAP_MS));
    }
    $out.seq = (($out.seq + 1) & MAX_U16);
    if ($seq != 0) {
        $out.seq = $seq;
    }
    def x as Exchange init newExchange($out, $step, $tag, $out.seq, $body);
    $out.exchanges[] = analyse($out, sendRaw($out, encoding.fromText("hex", $x.request), $x));
    return $out;
}

/**
 * Set the decoded summary of the last exchange.
 *
 * @param s {Session} the session
 * @param text {string} the summary
 * @return {Session} the session
 */
func noted(s as Session, text as string) as Session {
    def out as Session init $s;
    def last as int init len($out.exchanges) - 1;
    $out.exchanges[$last].decoded = $text;
    return $out;
}

/**
 * Whether the last exchange's reply is one the deck reads.
 *
 * @param s {Session} the session
 * @return {bool} true when the deck read it
 */
func lastRead(s as Session) as bool {
    return $s.exchanges[len($s.exchanges) - 1].deckReads == "ok";
}

/**
 * App info: never encrypted; sets the session's `enc_rand` and clock offset.
 *
 * @param s {Session} the session
 * @return {Session} the session, with what app info says
 */
export func recordAppInfo(s as Session) as Session {
    def now as time.Time init time.now();
    def out as Session init send(
        $s,
        "appInfo",
        TAG_APP_INFO,
        0,
        appInfoBody(time.unix($now), localText($now)));
    if (not lastRead($out)) {
        return $out;
    }
    try {
        def info as AppInfo init appInfoOf(bodyOf($out, $out.exchanges[len($out.exchanges) - 1]));
        $out.encRand = $info.encRand;
        $out.clockOffset = $info.timestamp - time.unix(time.now());
        $out = noted($out, json.encode($info));
    } catch (e) {
        $out = noted($out, $e.kind + ": " + $e.message);
    }
    return $out;
}

/**
 * A heartbeat. Its request is plaintext; the recording shows whether the
 * reply is.
 *
 * @param s {Session} the session
 * @return {Session} the session
 */
export func recordHeartbeat(s as Session) as Session {
    def now as time.Time init time.now();
    def out as Session init send(
        $s,
        "heartbeat",
        TAG_HEARTBEAT,
        0,
        heartbeatBody(time.unix($now) + $s.clockOffset, localText($now)));
    if (lastRead($out)) {
        try {
            $out = noted(
                $out,
                json.encode(heartbeatOf(bodyOf($out, $out.exchanges[len($out.exchanges) - 1]))));
        } catch (e) {
            $out = noted($out, $e.kind + ": " + $e.message);
        }
    }
    return $out;
}

/**
 * Live data, every package, with the raw integers beside the scaled values
 * so they can be held against the vendor's app.
 *
 * @param s {Session} the session
 * @param step {string} the step's name
 * @param seq {int} the first request's sequence number; 0 for the next
 * @param clockShift {int} seconds added to the request's time (0 normally)
 * @return {Session} the session
 */
export func recordRealData(s as Session, step as string, seq as int, clockShift as int) as Session {
    def out as Session init $s;
    def packages as list of list of protobuf.Field init [];
    def count as int init 1;
    def p as int init 0;
    def first as int init $seq;
    while ($p < $count) {
        def now as time.Time init time.now();
        $out = send(
            $out,
            $step + "/" + convert.toString($p),
            TAG_REAL_DATA,
            $first,
            realDataBody(time.unix($now) + $out.clockOffset + $clockShift, localText($now), $p));
        $first = 0;
        if (not lastRead($out)) {
            return $out;
        }
        try {
            def pkg as list of protobuf.Field init realDataPackage(bodyOf(
                $out,
                $out.exchanges[len($out.exchanges) - 1]));
            $packages[] = $pkg;
            $out = noted($out, rawFields($pkg));
            if ($p == 0) {
                $count = packageCount($pkg);
            }
        } catch (e) {
            return noted($out, $e.kind + ": " + $e.message);
        }
        $p = $p + 1;
    }
    try {
        def merged as string init json.encode(realDataOf(mergePackages($packages)));
        def last as string init $out.exchanges[len($out.exchanges) - 1].decoded;
        $out = noted($out, $last + "\nmerged and scaled: " + $merged);
    } catch (e) {
        $out = noted($out, $e.kind + ": " + $e.message);
    }
    return $out;
}

/**
 * Turn performance mode on and record the acknowledgement.
 *
 * @param s {Session} the session
 * @return {Session} the session
 */
export func recordPerformanceMode(s as Session) as Session {
    def out as Session init send(
        $s,
        "performanceMode",
        TAG_COMMAND,
        0,
        commandBody(time.unix(time.now()) + $s.clockOffset, ACTION_PERFORMANCE_MODE));
    if (lastRead($out)) {
        try {
            def ack as CommandAck init commandAckOf(
                bodyOf($out, $out.exchanges[len($out.exchanges) - 1]),
                ACTION_PERFORMANCE_MODE);
            $out = noted($out, json.encode($ack));
        } catch (e) {
            $out = noted($out, $e.kind + ": " + $e.message);
        }
    }
    return $out;
}

/**
 * Two heartbeats a short gap apart, to see whether the DTU needs the two
 * seconds.
 *
 * @param s {Session} the session
 * @param gapMs {int} the gap to try, in milliseconds
 * @return {Session} the session
 */
export func recordShortGap(s as Session, gapMs as int) as Session {
    def out as Session init recordHeartbeat($s);
    time.sleep(time.fromMilliseconds($gapMs));
    def now as time.Time init time.now();
    $out.seq = ($out.seq + 1) & MAX_U16;
    def x as Exchange init newExchange(
        $out,
        "heartbeat after " + convert.toString($gapMs) + " ms",
        TAG_HEARTBEAT,
        $out.seq,
        heartbeatBody(time.unix($now) + $out.clockOffset, localText($now)));
    $out.exchanges[] = analyse($out, sendRaw($out, encoding.fromText("hex", $x.request), $x));
    return $out;
}

/**
 * Every field of a package as `number=value` (varints) or `number:<n bytes>`,
 * nested messages one level down, so raw integers can be read next to the
 * vendor's app.
 *
 * @param fields {list of protobuf.Field} the package
 * @return {string} the fields, one line
 */
func rawFields(fields as list of protobuf.Field) as string {
    def parts as list of string init [];
    for (def f in $fields) {
        if ($f.wire == "varint") {
            $parts[] = convert.toString($f.number) + "=" + convert.toString($f.value);
            continue;
        }
        if ($f.wire != "bytes") {
            $parts[] = convert.toString($f.number) + ":" + $f.wire;
            continue;
        }
        def inner as string init "";
        try {
            def nested as list of protobuf.Field init protobuf.decode($f.data);
            def bits as list of string init [];
            for (def g in $nested) {
                if ($g.wire == "varint") {
                    $bits[] = convert.toString($g.number) + "=" + convert.toString($g.value);
                }
            }
            $inner = '{' + strings.join($bits, " ") + '}';
        } catch (e) {
            $inner = "<" + convert.toString(len($f.data)) + " bytes>";
        }
        $parts[] = convert.toString($f.number) + ":" + $inner;
    }
    return strings.join($parts, " ");
}

/**
 * The recording as JSON. It holds the DTU's `enc_rand` and serial numbers:
 * keep it private, never commit it.
 *
 * @param s {Session} the session
 * @return {string} the JSON
 */
export func report(s as Session) as string {
    def doc as json.Value init json.map();
    $doc = json.set($doc, "/host", json.scalar($s.host));
    $doc = json.set($doc, "/encRand", json.scalar(encoding.toText("hex", $s.encRand)));
    $doc = json.set($doc, "/clockOffset", json.scalar($s.clockOffset));
    $doc = json.set(
        $doc,
        "/recordedAt",
        json.scalar(time.format(time.now(), "%Y-%m-%d %H:%M:%S %z")));
    $doc = json.set($doc, "/exchanges", json.decode(json.encode($s.exchanges)));
    return json.encodePretty($doc);
}

/**
 * The answers the hardware check is for, one line each.
 *
 * @param s {Session} the session
 * @return {list of string} the findings
 */
export func findings(s as Session) as list of string {
    def out as list of string init [];
    $out[] = "DTU encrypts: " + convert.toString(len($s.encRand) == ENC_RAND_SIZE) +
        "; clock offset " + convert.toString($s.clockOffset) + " s";
    def biggest as int init 0;
    for (def x in $s.exchanges) {
        def size as int init len($x.reply) // 2;
        if ($size > $biggest) {
            $biggest = $size;
        }
        def state as string init "no reply (" + $x.error + ")";
        if ($x.replyTag >= 0) {
            def sealed as string init "plaintext";
            if ($x.trailing == GCM_TAG_SIZE) {
                $sealed = "encrypted";
            } elseif ($x.trailing != 0) {
                $sealed = convert.toString($x.trailing) + " bytes after the length";
            }
            $state = tagText($x.replyTag) + " " + $sealed + ", tag " + yes($x.tagAsExpected) +
                ", seq echoed " + yes($x.seqEchoed) + ", crc " + yes($x.crcOk) + ", deck: " +
                $x.deckReads;
        }
        $out[] = $x.step + " (" + tagText($x.requestTag) + " seq " + convert.toString($x.seq) +
            ", request " + sealedText($x.requestSealed) + ", " + convert.toString($x.elapsedMs) +
            " ms): " + $state;
    }
    $out[] = "largest reply: " + convert.toString($biggest) + " bytes (over 1024: " +
        convert.toString($biggest > 1024) + ")";
    return $out;
}

/**
 * `"ok"` or `"NO"`.
 *
 * @param b {bool} the value
 * @return {string} the word
 */
func yes(b as bool) as string {
    if ($b) {
        return "ok";
    }
    return "NO";
}

/**
 * How a request went out.
 *
 * @param sealed {bool} whether it was encrypted
 * @return {string} the word
 */
func sealedText(sealed as bool) as string {
    if ($sealed) {
        return "encrypted";
    }
    return "plaintext";
}
