# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The client: one TCP connection per request, as the DTU expects. Each
# exchange connects, writes the request, reads the 10-byte header, then
# exactly the rest of the frame it announces, and closes. Requests to one DTU
# are paced: at least `MIN_GAP_MS` from the end of one to the start of the
# next. The sequence number starts at random and runs on across requests, so
# the encryption's nonces repeat as late as the 16-bit counter allows.

/** The DTU's local port. */
export def const PORT as int init 10081;

/** The least time between two requests to one DTU, in milliseconds. */
export def const MIN_GAP_MS as int init 2000;

/** The default deadline for connecting, and for each read and write, in milliseconds. */
export def const TIMEOUT_MS as int init 10000;

/**
 * How to reach a DTU. Build it with `options` and the `with*` functions.
 *
 * @field host {string} the DTU's host name or IP address
 * @field port {int} its port, `PORT` unless changed
 * @field timeoutMs {int} the deadline for connecting and for each read and
 *   write, in milliseconds; 0 for `TIMEOUT_MS`
 * @field encRand {bytes} the DTU's 16-byte `enc_rand` when it encrypts;
 *   empty for a plaintext DTU
 * @field clockOffset {int} the DTU's clock minus the host's, in seconds
 */
export def struct Options {
    host as string,
    port as int,
    timeoutMs as int,
    encRand as bytes,
    clockOffset as int
};

/**
 * Where one DTU's requests stand: the last sequence number and when the last
 * exchange ended.
 *
 * @field sequence {int} the last sequence number sent
 * @field lastMs {int} when the last exchange ended, Unix milliseconds; 0
 *   before the first
 */
def struct Pacing {
    sequence as int,
    lastMs as int
};

/**
 * A DTU to talk to. Copies share the pacing and the sequence number, and
 * calls from several tasks take turns.
 *
 * @field opts {Options} how to reach it
 * @field gapMs {int} the least time between two requests, in milliseconds
 * @field pacing {channel of Pacing} internal: the sequence and the time of the
 *   last exchange, held by the call in progress
 */
export def struct Dtu {
    opts as Options,
    gapMs as int,
    pacing as channel of Pacing
};

/**
 * Options as a DTU is opened with: every field checked, the host trimmed and
 * a deadline of 0 replaced by `TIMEOUT_MS`.
 *
 * @param o {Options} the options
 * @return {Options} the checked options
 * @throws {HoymilesError} stage `"input"` for a blank host, a port outside 1
 *   to 65535, a negative deadline or an `encRand` that is not empty or 16
 *   bytes
 */
func checked(o as Options) as Options {
    def out as Options init $o;
    $out.host = strings.trim($o.host);
    if ($out.host == "" or strings.contains($out.host, " ")) {
        fail("input", 0, "the DTU's host is " + json.encode($o.host));
    }
    if ($o.port < 1 or $o.port > MAX_U16) {
        fail("input", 0, "the port " + convert.toString($o.port) + " is not 1 to 65535");
    }
    if ($o.timeoutMs < 0) {
        fail("input", 0, "the timeout " + convert.toString($o.timeoutMs) + " ms is negative");
    }
    if ($o.timeoutMs == 0) {
        $out.timeoutMs = TIMEOUT_MS;
    }
    checkEncRand($o.encRand);
    return $out;
}

/**
 * Options for a DTU at a host, with the default port and deadline, no
 * encryption and no clock offset.
 *
 * @param host {string} the DTU's host name or IP address
 * @return {Options} the options
 * @throws {HoymilesError} stage `"input"` for a blank host
 */
export func options(host as string) as Options {
    return checked(Options{
        host: $host,
        port: PORT,
        timeoutMs: TIMEOUT_MS,
        encRand: encoding.fromText("hex", ""),
        clockOffset: 0
    });
}

/**
 * The options with another port.
 *
 * @param o {Options} the options
 * @param port {int} the port, 1 to 65535
 * @return {Options} the changed options
 * @throws {HoymilesError} stage `"input"` for a port outside 1 to 65535, or
 *   another field `open` refuses
 */
export func withPort(o as Options, port as int) as Options {
    def out as Options init $o;
    $out.port = $port;
    return checked($out);
}

/**
 * The options with another deadline.
 *
 * @param o {Options} the options
 * @param ms {int} the deadline for connecting and for each read and write, in
 *   milliseconds; 0 for `TIMEOUT_MS`
 * @return {Options} the changed options
 * @throws {HoymilesError} stage `"input"` for a negative deadline, or another
 *   field `open` refuses
 */
export func withTimeout(o as Options, ms as int) as Options {
    def out as Options init $o;
    $out.timeoutMs = $ms;
    return checked($out);
}

/**
 * The options for a DTU that encrypts. `openAuto` finds the value itself;
 * this is for a program that keeps it.
 *
 * @param o {Options} the options
 * @param encRand {bytes} the DTU's 16-byte `enc_rand` (`AppInfo.encRand`);
 *   empty for a plaintext DTU
 * @return {Options} the changed options
 * @throws {HoymilesError} stage `"input"` for any other length, or another
 *   field `open` refuses
 */
export func withEncryption(o as Options, encRand as bytes) as Options {
    def out as Options init $o;
    $out.encRand = $encRand;
    return checked($out);
}

/**
 * The options with the DTU's clock offset, which timestamped requests add to
 * the host's clock. `openAuto` measures it.
 *
 * @param o {Options} the options
 * @param seconds {int} the DTU's clock minus the host's, in seconds
 * @return {Options} the changed options
 */
export func withClockOffset(o as Options, seconds as int) as Options {
    def out as Options init $o;
    $out.clockOffset = $seconds;
    return $out;
}

/**
 * A DTU to talk to. Nothing is sent until the first request.
 *
 * @param o {Options} how to reach it
 * @return {Dtu} the DTU
 * @throws {HoymilesError} stage `"input"` for a blank host, a port outside 1
 *   to 65535, a negative deadline or an `encRand` that is not empty or 16
 *   bytes
 */
export func open(o as Options) as Dtu {
    return openPaced($o, MIN_GAP_MS, crypto.randInt(0, MAX_U16));
}

/**
 * A DTU with its own gap between requests and its own first sequence number,
 * for tests against a fake DTU.
 *
 * @param o {Options} how to reach it
 * @param gapMs {int} the least time between two requests, in milliseconds
 * @param last {int} the sequence number before the first request's
 * @return {Dtu} the DTU
 * @throws {HoymilesError} stage `"input"` as `open`
 */
func openPaced(o as Options, gapMs as int, last as int) as Dtu {
    def d as Dtu init Dtu{opts: checked($o), gapMs: $gapMs, pacing: channel.make(1)};
    channel.send($d.pacing, Pacing{sequence: $last, lastMs: 0});
    return $d;
}

/**
 * The DTU's options, from now on with its encryption and clock offset as its
 * app info gives them, sharing the pacing of the DTU it came from. App info
 * without a timestamp says nothing about the clock: the offset stays.
 *
 * @param d {Dtu} the DTU
 * @param info {AppInfo} its app info
 * @param now {int} the host clock when the reply came, Unix seconds
 * @return {Dtu} the DTU as `openAuto` returns it
 */
func tuned(d as Dtu, info as AppInfo, now as int) as Dtu {
    def out as Dtu init $d;
    $out.opts.encRand = $info.encRand;
    if ($info.timestamp != 0) {
        $out.opts.clockOffset = $info.timestamp - $now;
    }
    return $out;
}

/**
 * Open a DTU and ask for its app info first: it says whether the DTU encrypts
 * (and with which key source) and what its clock reads, so the returned DTU
 * has both set. A DTU that does not report its clock keeps the clock offset
 * given.
 *
 * @param o {Options} how to reach it; its encryption is replaced, and its
 *   clock offset when the DTU reports its clock
 * @return {Dtu} the DTU, ready for encrypted requests where it needs them
 * @throws {HoymilesError} stage `"input"` as `open`, and for a reply the deck
 *   cannot accept
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"` or `"limit"` as for every
 *   request
 */
export func openAuto(o as Options) as Dtu {
    def d as Dtu init open($o);
    def info as AppInfo init appInfo($d);
    return tuned($d, $info, time.unix(time.now()));
}

/**
 * The DTU's app info: serials, versions, whether it encrypts, its clock. Never
 * encrypted, so it works before the DTU's encryption is known.
 *
 * @param d {Dtu} the DTU
 * @return {AppInfo} its app info
 * @throws {HoymilesError} for a reply the deck cannot accept
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"`, `"limit"` or `"cancelled"`
 */
export func appInfo(d as Dtu) as AppInfo {
    def now as time.Time init time.now();
    def body as bytes init exchange(
        $d,
        TAG_APP_INFO,
        appInfoBody(time.unix($now), localText($now)));
    return appInfoOf($body);
}

/**
 * The DTU's live data, every package of the reading merged.
 *
 * @param d {Dtu} the DTU
 * @return {RealData} the reading
 * @throws {HoymilesError} for a reply the deck cannot accept
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"limit"` past `MAX_PACKAGES` packages; `"timeout"`,
 *   `"closed"` or `"cancelled"`
 */
export func realData(d as Dtu) as RealData {
    def packages as list of list of protobuf.Field init [];
    def count as int init 1;
    def p as int init 0;
    while ($p < $count) {
        def now as time.Time init time.now();
        def body as bytes init exchange(
            $d,
            TAG_REAL_DATA,
            realDataBody(time.unix($now) + $d.opts.clockOffset, localText($now), $p));
        $packages[] = realDataPackage($body);
        if ($p == 0) {
            $count = packageCount($packages[0]);
        }
        $p = $p + 1;
    }
    return realDataOf(mergePackages($packages));
}

/**
 * A heartbeat: a cheap request that shows the DTU answers.
 *
 * @param d {Dtu} the DTU
 * @return {Heartbeat} its reply
 * @throws {HoymilesError} for a reply the deck cannot accept
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"`, `"limit"` or `"cancelled"`
 */
export func heartbeat(d as Dtu) as Heartbeat {
    def now as time.Time init time.now();
    def body as bytes init exchange(
        $d,
        TAG_HEARTBEAT,
        heartbeatBody(time.unix($now) + $d.opts.clockOffset, localText($now)));
    return heartbeatOf($body);
}

/**
 * Ask the DTU to refresh its data faster (performance mode, action 33), for a
 * program that polls more often than about every 35 seconds. The DTU forgets
 * it when it restarts, so such a program sends it again now and then.
 *
 * @param d {Dtu} the DTU
 * @return {CommandAck} the DTU's acknowledgement
 * @throws {HoymilesError} stage `"refused"` when the DTU answers with an error
 *   code, and for a reply the deck cannot accept
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"`, `"limit"` or `"cancelled"`
 */
export func enablePerformanceMode(d as Dtu) as CommandAck {
    def now as int init time.unix(time.now()) + $d.opts.clockOffset;
    def body as bytes init exchange($d, TAG_COMMAND, commandBody($now, ACTION_PERFORMANCE_MODE));
    return commandAckOf($body, ACTION_PERFORMANCE_MODE);
}

/**
 * The host's local time as requests carry it.
 *
 * @param t {time.Time} the instant
 * @return {string} `YYYY-MM-DD hh:mm:ss`
 */
func localText(t as time.Time) as string {
    return time.format($t, "%Y-%m-%d %H:%M:%S");
}

/**
 * The tag a reply carries: the request's high byte minus one (0xA311 is
 * answered by 0xA211, 0x2305 by 0x2205).
 *
 * @param tag {int} the request's tag
 * @return {int} the reply's tag
 */
func replyTagOf(tag as int) as int {
    return (((($tag >> 8) - 1) & 0xFF) << 8) | ($tag & 0xFF);
}

/**
 * The `host:port` to dial, with an IPv6 address in brackets.
 *
 * @param o {Options} the options
 * @return {string} the address
 */
func dialAddress(o as Options) as string {
    if (strings.contains($o.host, ":") and not strings.startsWith($o.host, "[")) {
        return "[" + $o.host + "]:" + convert.toString($o.port);
    }
    return $o.host + ":" + convert.toString($o.port);
}

/**
 * One request and its reply, paced: wait out the gap since the last exchange,
 * send under the next sequence number, read the reply whole and check it.
 *
 * @param d {Dtu} the DTU
 * @param tag {int} the request's command tag
 * @param body {bytes} the request's plaintext body
 * @return {bytes} the reply's plaintext body
 * @throws {HoymilesError} stage `"frame"` for a reply with another tag, and
 *   every stage `readFrame` throws
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"`, `"limit"` or `"cancelled"`
 */
func exchange(d as Dtu, tag as int, body as bytes) as bytes {
    def p as Pacing init channel.recv($d.pacing);
    def reply as Frame;
    try {
        def waited as int init time.unixMilliseconds(time.now()) - $p.lastMs;
        if ($p.lastMs > 0 and $waited < $d.gapMs) {
            # a clock that went back counts as no time passed, never as more
            def wait as int init $d.gapMs - math.max($waited, 0);
            time.sleep(time.fromMilliseconds($wait));
        }
        $p.sequence = ($p.sequence + 1) & MAX_U16;
        $reply = roundTrip($d.opts, buildFrame($tag, $p.sequence, $body, $d.opts.encRand));
    } catch (e) {
        $p.lastMs = time.unixMilliseconds(time.now());
        channel.send($d.pacing, $p);
        throw $e;
    }
    $p.lastMs = time.unixMilliseconds(time.now());
    channel.send($d.pacing, $p);
    if ($reply.tag != replyTagOf($tag)) {
        fail(
            "frame",
            $tag,
            tagText($tag) + ": the reply's tag is " + tagText($reply.tag) +
                ", not " + tagText(replyTagOf($tag)));
    }
    return $reply.body;
}

/**
 * Connect, send a frame, read the reply frame and close, each step under the
 * options' deadline.
 *
 * @param o {Options} how to reach the DTU
 * @param request {bytes} the request frame
 * @return {Frame} the reply, read and checked
 * @throws {HoymilesError} every stage `readFrame` throws
 * @throws {net.NetError} kind `"net"` when the DTU cannot be reached
 * @throws {Error} kind `"timeout"`, `"closed"`, `"limit"` or `"cancelled"`
 */
func roundTrip(o as Options, request as bytes) as Frame {
    def conn as net.Conn init net.connect(
        dialAddress($o),
        net.ConnectOptions{timeoutMs: $o.timeoutMs});
    def raw as bytes;
    try {
        net.setWriteDeadline($conn, $o.timeoutMs);
        net.writeBytes($conn, $request);
        net.setReadDeadline($conn, $o.timeoutMs);
        def header as bytes init net.readN($conn, HEADER_SIZE);
        def size as int init frameSize($header, $o.encRand);
        $raw = binary.join([$header, net.readN($conn, $size - HEADER_SIZE)]);
    } catch (e) {
        net.close($conn);
        throw $e;
    }
    net.close($conn);
    return readFrame($raw, $o.encRand);
}
