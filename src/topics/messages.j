# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# The protobuf bodies. The names are back to front, as in the vendor's own
# files: a `*ResDTO` is what the app sends and a `*ReqDTO` what the DTU
# answers. A request is written as hoymiles-wifi writes it (proto3: fields in
# number order, zero values left out); a reply is read by field number into a
# typed struct, with unknown fields ignored.
#
#   app info   0xA301 -> 0xA201   APPInfoDataResDTO / APPInfoDataReqDTO
#   heartbeat  0xA302 -> 0xA202   HBResDTO / HBReqDTO
#   live data  0xA311 -> 0xA211   RealDataNewResDTO / RealDataNewReqDTO
#   command    0xA305 -> 0xA205   CommandResDTO / CommandReqDTO

/** The command tag of app info. */
def const TAG_APP_INFO as int init 0xA301;

/** The command tag of the heartbeat. */
def const TAG_HEARTBEAT as int init 0xA302;

/** The command tag of live data. */
def const TAG_REAL_DATA as int init 0xA311;

/** The command tag of a local command. */
def const TAG_COMMAND as int init 0xA305;

/** The command action that makes the DTU refresh its data faster. */
def const ACTION_PERFORMANCE_MODE as int init 33;

/** The `offset` every request carries, as the vendor's app sends it. */
def const REQUEST_OFFSET as int init 28800;

/** The bit of `APPDtuInfoMO.dfs` that says the DTU encrypts. */
def const ENCRYPTED_BIT as int init 25;

/** The most live-data packages a DTU may announce (`ap`). */
export def const MAX_PACKAGES as int init 64;

/** The most fields one message level may hold. */
export def const MAX_FIELDS as int init 65536;

/** The live-data fields that repeat, and so add up across packages. */
def const REPEATED_REAL_DATA as list of int init [6, 7, 8, 9, 10, 11];

/**
 * An inverter as app info lists it.
 *
 * @field serial {string} its serial number, lowercase hex (`116100000001`)
 * @field swVersion {int} its firmware version, as the DTU encodes it
 * @field hwVersion {int} its hardware version
 * @field hwPartNumber {int} its hardware part number
 * @field gridProfileCode {int} its grid profile code
 * @field gridProfile {int} its grid profile
 */
export def struct InverterInfo {
    serial as string,
    swVersion as int,
    hwVersion as int,
    hwPartNumber as int,
    gridProfileCode as int,
    gridProfile as int
};

/**
 * What a DTU says about itself: always plaintext, and the way to learn whether
 * it encrypts.
 *
 * @field dtuSerial {string} the DTU's serial number
 * @field timestamp {int} the DTU's clock, Unix seconds
 * @field dtuSwVersion {int} the DTU's firmware version, as the DTU encodes it
 * @field dtuHwVersion {int} the DTU's hardware version
 * @field encrypted {bool} whether the DTU encrypts (firmware V01.x)
 * @field encRand {bytes} the 16 bytes its key derives from; empty when it
 *   does not encrypt
 * @field inverters {list of InverterInfo} the inverters it serves
 */
export def struct AppInfo {
    dtuSerial as string,
    timestamp as int,
    dtuSwVersion as int,
    dtuHwVersion as int,
    encrypted as bool,
    encRand as bytes,
    inverters as list of InverterInfo
};

/**
 * One PV input of an inverter.
 *
 * @field serial {string} the inverter's serial number, lowercase hex
 * @field port {int} the input, from 1
 * @field voltageV {float} its voltage, V
 * @field currentA {float} its current, A
 * @field powerW {float} its power, W
 * @field energyTotalWh {int} its lifetime energy, Wh
 * @field energyDailyWh {int} its energy today, Wh
 * @field errorCode {int} its error code; 0 for none
 */
export def struct PvPort {
    serial as string,
    port as int,
    voltageV as float,
    currentA as float,
    powerW as float,
    energyTotalWh as int,
    energyDailyWh as int,
    errorCode as int
};

/**
 * A single-phase inverter's grid side. The scale factors are the usual
 * Hoymiles ones and still to be confirmed on hardware.
 *
 * @field serial {string} its serial number, lowercase hex
 * @field firmware {int} its firmware version, as the DTU encodes it
 * @field voltageV {float} grid voltage, V
 * @field frequencyHz {float} grid frequency, Hz
 * @field activePowerW {float} active power, W
 * @field reactivePowerVar {float} reactive power, var
 * @field currentA {float} grid current, A
 * @field powerFactor {float} power factor, 0 to 1
 * @field temperatureC {float} temperature, °C
 * @field warnings {int} its warning count
 * @field linkStatus {int} its link status, as the DTU reports it
 * @field powerLimitPct {float} its power limit, % of its rating
 */
export def struct Inverter {
    serial as string,
    firmware as int,
    voltageV as float,
    frequencyHz as float,
    activePowerW as float,
    reactivePowerVar as float,
    currentA as float,
    powerFactor as float,
    temperatureC as float,
    warnings as int,
    linkStatus as int,
    powerLimitPct as float
};

/**
 * Live data: every package of one reading, merged.
 *
 * @field dtuSerial {string} the DTU's serial number
 * @field timestamp {int} when the DTU took the reading, Unix seconds
 * @field firmware {int} the DTU's firmware version, as it encodes it
 * @field powerW {float} the power of every inverter together, W
 * @field dailyEnergyWh {int} their energy today, Wh
 * @field ports {list of PvPort} every PV input, in the DTU's order
 * @field inverters {list of Inverter} every single-phase inverter
 */
export def struct RealData {
    dtuSerial as string,
    timestamp as int,
    firmware as int,
    powerW as float,
    dailyEnergyWh as int,
    ports as list of PvPort,
    inverters as list of Inverter
};

/**
 * A DTU's acknowledgement of a command.
 *
 * @field dtuSerial {string} the DTU's serial number
 * @field time {int} the DTU's clock, Unix seconds
 * @field action {int} the command's action
 * @field tid {int} the transaction id the DTU gives it
 */
export def struct CommandAck {
    dtuSerial as string,
    time as int,
    action as int,
    tid as int
};

/**
 * A heartbeat reply.
 *
 * @field dtuSerial {string} the DTU's serial number
 * @field deviceSerial {string} the device serial number it reports, if any
 * @field time {int} the DTU's clock, Unix seconds
 * @field csq {int} its signal quality, as it reports it
 */
export def struct Heartbeat {
    dtuSerial as string,
    deviceSerial as string,
    time as int,
    csq as int
};

/**
 * The fields of a request that are there, in number order: proto3 leaves a
 * zero value out.
 *
 * @param fields {list of protobuf.Field} candidates, in number order
 * @return {bytes} the encoded message
 */
func encodeSet(fields as list of protobuf.Field) as bytes {
    def kept as list of protobuf.Field init [];
    for (def f in $fields) {
        if (($f.wire == "varint" and $f.value != 0) or ($f.wire == "bytes" and len($f.data) > 0)) {
            $kept[] = $f;
        }
    }
    return protobuf.encode($kept);
}

/**
 * The body of an app info request (`APPInfoDataResDTO`).
 *
 * @param now {int} the host clock, Unix seconds
 * @param local {string} the host's local time, `YYYY-MM-DD hh:mm:ss`
 * @return {bytes} the body
 */
func appInfoBody(now as int, local as string) as bytes {
    return encodeSet([
        protobuf.bytesField(1, encoding.encode("utf-8", $local)),
        protobuf.varintField(2, REQUEST_OFFSET),
        protobuf.varintField(5, $now)
    ]);
}

/**
 * The body of a heartbeat request (`HBResDTO`).
 *
 * @param now {int} the DTU's clock as the host reckons it, Unix seconds
 * @param local {string} the host's local time, `YYYY-MM-DD hh:mm:ss`
 * @return {bytes} the body
 */
func heartbeatBody(now as int, local as string) as bytes {
    return encodeSet([
        protobuf.varintField(1, REQUEST_OFFSET),
        protobuf.varintField(2, $now),
        protobuf.bytesField(3, encoding.encode("utf-8", $local))
    ]);
}

/**
 * The body of a live-data request (`RealDataNewResDTO`) for one package.
 *
 * @param now {int} the DTU's clock as the host reckons it, Unix seconds
 * @param local {string} the host's local time, `YYYY-MM-DD hh:mm:ss`
 * @param package {int} the package asked for, from 0
 * @return {bytes} the body
 */
func realDataBody(now as int, local as string, package as int) as bytes {
    return encodeSet([
        protobuf.bytesField(1, encoding.encode("utf-8", $local)),
        protobuf.varintField(2, $package),
        protobuf.varintField(4, REQUEST_OFFSET),
        protobuf.varintField(5, $now)
    ]);
}

/**
 * The body of a local command (`CommandResDTO`) without data, as performance
 * mode sends it: one package.
 *
 * @param now {int} the DTU's clock as the host reckons it, Unix seconds
 * @param action {int} the command's action
 * @return {bytes} the body
 */
func commandBody(now as int, action as int) as bytes {
    return encodeSet([
        protobuf.varintField(1, $now),
        protobuf.varintField(2, $action),
        protobuf.varintField(4, 1)
    ]);
}

/**
 * A command's acknowledgement from its reply body (`CommandReqDTO`).
 *
 * @param body {bytes} the plaintext body
 * @param action {int} the action that was sent
 * @return {CommandAck} the acknowledgement
 * @throws {HoymilesError} stage `"refused"` for a non-zero `err_code`, with
 *   the code in `errCode`; `"decode"` for a body that is not the message, is
 *   empty, or acknowledges another action
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields
 */
func commandAckOf(body as bytes, action as int) as CommandAck {
    def tag as int init 0xA205;
    def m as list of protobuf.Field init fieldsOf($tag, $body);
    requireFields($tag, $m);
    def code as int init intOf($tag, $m, 5);
    if ($code != 0) {
        throw HoymilesError{
            kind: ERROR_KIND,
            message: "hoymiles: " + tagText($tag) + ": the DTU refused action " +
                convert.toString($action) + " with error code " + convert.toString($code),
            command: $tag,
            stage: "refused",
            errCode: $code
        };
    }
    def ack as CommandAck init CommandAck{
        dtuSerial: textOf($tag, $m, 1),
        time: intOf($tag, $m, 2),
        action: intOf($tag, $m, 3),
        tid: intOf($tag, $m, 6)
    };
    if ($ack.action != $action) {
        fail(
            "decode",
            $tag,
            tagText($tag) + ": the DTU acknowledged action " +
                convert.toString($ack.action) + ", not " + convert.toString($action));
    }
    return $ack;
}

/**
 * One message level of a reply, at most `MAX_FIELDS` fields.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param body {bytes} the encoded message
 * @return {list of protobuf.Field} its fields
 * @throws {HoymilesError} stage `"decode"` for bytes that are not protobuf
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields
 */
func fieldsOf(tag as int, body as bytes) as list of protobuf.Field {
    try {
        return protobuf.decode($body, protobuf.DecodeOptions{maxFields: MAX_FIELDS});
    } catch (e) {
        if ($e.kind != "protobuf") {
            throw $e;
        }
        fail("decode", $tag, tagText($tag) + ": the reply is not protobuf: " + $e.message);
    }
    return [];
}

/**
 * The last occurrence of a field (proto3: the last one wins), checked for its
 * wire type.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @param wire {string} the wire type it must have
 * @return {list of protobuf.Field} the field, or `[]` when it is absent
 * @throws {HoymilesError} stage `"decode"` for another wire type
 */
func lastOf(
    tag as int,
    fields as list of protobuf.Field,
    n as int,
    wire as string) as list of protobuf.Field {
    def all as list of protobuf.Field init protobuf.find($fields, $n);
    if (len($all) == 0) {
        return [];
    }
    def f as protobuf.Field init $all[len($all) - 1];
    if ($f.wire != $wire) {
        fail(
            "decode",
            $tag,
            tagText($tag) + ": field " + convert.toString($n) + " is " + $f.wire +
                ", not " + $wire);
    }
    return [$f];
}

/**
 * An integer field; 0 when absent, as proto3 reads it.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @return {int} its value
 * @throws {HoymilesError} stage `"decode"` for another wire type
 */
func intOf(tag as int, fields as list of protobuf.Field, n as int) as int {
    def f as list of protobuf.Field init lastOf($tag, $fields, $n, "varint");
    if (len($f) == 0) {
        return 0;
    }
    return $f[0].value;
}

/**
 * An unsigned 64-bit field that must fit an `int`; 0 when absent.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @return {int} its value
 * @throws {HoymilesError} stage `"decode"` for another wire type or a value
 *   of 2^63 or more
 */
func uintOf(tag as int, fields as list of protobuf.Field, n as int) as int {
    def v as int init intOf($tag, $fields, $n);
    if ($v < 0) {
        fail(
            "decode",
            $tag,
            tagText($tag) + ": field " + convert.toString($n) + " is out of range");
    }
    return $v;
}

/**
 * A length-delimited field's bytes; empty when absent.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @return {bytes} its bytes
 * @throws {HoymilesError} stage `"decode"` for another wire type
 */
func bytesOf(tag as int, fields as list of protobuf.Field, n as int) as bytes {
    def f as list of protobuf.Field init lastOf($tag, $fields, $n, "bytes");
    if (len($f) == 0) {
        return encoding.fromText("hex", "");
    }
    return $f[0].data;
}

/**
 * A string field; `""` when absent.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @return {string} its text
 * @throws {HoymilesError} stage `"decode"` for another wire type or bytes
 *   that are not UTF-8
 */
func textOf(tag as int, fields as list of protobuf.Field, n as int) as string {
    def raw as bytes init bytesOf($tag, $fields, $n);
    try {
        return encoding.decode("utf-8", $raw);
    } catch (e) {
        if ($e.kind == "limit") {
            throw $e;
        }
        fail("decode", $tag, tagText($tag) + ": field " + convert.toString($n) + " is not UTF-8");
    }
    return "";
}

/**
 * Every occurrence of a nested message, each decoded one level.
 *
 * @param tag {int} the reply's command tag, for errors
 * @param fields {list of protobuf.Field} the message
 * @param n {int} the field number
 * @return {list of list of protobuf.Field} the nested messages, in order
 * @throws {HoymilesError} stage `"decode"` for another wire type or a nested
 *   message that is not protobuf
 */
func messagesOf(
    tag as int,
    fields as list of protobuf.Field,
    n as int) as list of list of protobuf.Field {
    def out as list of list of protobuf.Field init [];
    for (def f in protobuf.find($fields, $n)) {
        if ($f.wire != "bytes") {
            fail(
                "decode",
                $tag,
                tagText($tag) + ": field " + convert.toString($n) + " is " + $f.wire +
                    ", not a message");
        }
        $out[] = fieldsOf($tag, $f.data);
    }
    return $out;
}

/**
 * A serial number as the vendor's app writes it: lowercase hex, no prefix.
 *
 * @param n {int} the serial number
 * @return {string} the hex digits
 */
func serialText(n as int) as string {
    return io.sprintf("%d|base=16", $n);
}

/**
 * A scaled reading: the raw integer divided by its scale.
 *
 * @param raw {int} the value as the DTU sends it
 * @param scale {int} what one unit is divided into (10, 100, 1000)
 * @return {float} the value in its unit
 */
func scaled(raw as int, scale as int) as float {
    return convert.toFloat($raw) / convert.toFloat($scale);
}

/**
 * Refuse a reply that holds nothing: the DTU answered, but with no message.
 *
 * @param tag {int} the reply's command tag
 * @param fields {list of protobuf.Field} the message
 * @throws {HoymilesError} stage `"decode"` when it is empty
 */
func requireFields(tag as int, fields as list of protobuf.Field) {
    if (len($fields) == 0) {
        fail("decode", $tag, tagText($tag) + ": the reply is empty");
    }
}

/**
 * App info from its reply body (`APPInfoDataReqDTO`).
 *
 * @param body {bytes} the plaintext body
 * @return {AppInfo} the DTU's account of itself
 * @throws {HoymilesError} stage `"decode"` for a body that is not the message,
 *   is empty, or says the DTU encrypts without a 16-byte `enc_rand`
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields in one level
 */
func appInfoOf(body as bytes) as AppInfo {
    def tag as int init 0xA201;
    def m as list of protobuf.Field init fieldsOf($tag, $body);
    requireFields($tag, $m);
    def out as AppInfo;
    $out.dtuSerial = textOf($tag, $m, 1);
    $out.timestamp = uintOf($tag, $m, 2);
    $out.encRand = encoding.fromText("hex", "");
    def infos as list of list of protobuf.Field init messagesOf($tag, $m, 8);
    if (len($infos) > 0) {
        def d as list of protobuf.Field init $infos[len($infos) - 1];
        $out.dtuSwVersion = intOf($tag, $d, 2);
        $out.dtuHwVersion = intOf($tag, $d, 3);
        $out.encrypted = ((intOf($tag, $d, 24) >> ENCRYPTED_BIT) & 1) == 1;
        if ($out.encrypted) {
            $out.encRand = bytesOf($tag, $d, 27);
            if (len($out.encRand) != ENC_RAND_SIZE) {
                fail(
                    "decode",
                    $tag,
                    tagText($tag) + ": the DTU encrypts, but its enc_rand is " +
                        convert.toString(len($out.encRand)) + " bytes, not 16");
            }
        }
    }
    for (def pv in messagesOf($tag, $m, 11)) {
        $out.inverters[] = InverterInfo{
            serial: serialText(intOf($tag, $pv, 2)),
            swVersion: intOf($tag, $pv, 4),
            hwVersion: intOf($tag, $pv, 6),
            hwPartNumber: intOf($tag, $pv, 5),
            gridProfileCode: intOf($tag, $pv, 7),
            gridProfile: intOf($tag, $pv, 8)
        };
    }
    return $out;
}

/**
 * A heartbeat from its reply body (`HBReqDTO`).
 *
 * @param body {bytes} the plaintext body
 * @return {Heartbeat} the heartbeat
 * @throws {HoymilesError} stage `"decode"` for a body that is not the message
 *   or is empty
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields
 */
func heartbeatOf(body as bytes) as Heartbeat {
    def tag as int init 0xA202;
    def m as list of protobuf.Field init fieldsOf($tag, $body);
    requireFields($tag, $m);
    return Heartbeat{
        dtuSerial: textOf($tag, $m, 4),
        deviceSerial: textOf($tag, $m, 5),
        time: intOf($tag, $m, 2),
        csq: intOf($tag, $m, 3)
    };
}

/**
 * One live-data package from its reply body (`RealDataNewReqDTO`), as fields.
 *
 * @param body {bytes} the plaintext body
 * @return {list of protobuf.Field} the package
 * @throws {HoymilesError} stage `"decode"` for a body that is not protobuf or
 *   is empty
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields
 */
func realDataPackage(body as bytes) as list of protobuf.Field {
    def tag as int init 0xA211;
    def m as list of protobuf.Field init fieldsOf($tag, $body);
    requireFields($tag, $m);
    return $m;
}

/**
 * How many packages a reading has, from its first package (`ap`): at least
 * one.
 *
 * @param first {list of protobuf.Field} the first package
 * @return {int} the package count
 * @throws {HoymilesError} stage `"decode"` for a mistyped field
 * @throws {Error} kind `"limit"` past `MAX_PACKAGES`
 */
func packageCount(first as list of protobuf.Field) as int {
    def ap as int init intOf(0xA211, $first, 3);
    if ($ap > MAX_PACKAGES) {
        throw Error{
            kind: "limit",
            message: "hoymiles: 0xa211: the DTU announces " + convert.toString($ap) +
                " packages, more than " + convert.toString(MAX_PACKAGES),
            file: "",
            line: 0,
            col: 0
        };
    }
    if ($ap < 1) {
        return 1;
    }
    return $ap;
}

/**
 * Merge packages as protobuf's MergeFrom does, the way hoymiles-wifi joins
 * them: a repeated field adds its entries in order, a singular one takes the
 * later package's value where that package has one (proto3 sends no zero).
 *
 * @param packages {list of list of protobuf.Field} the packages, in order
 * @return {list of protobuf.Field} one message
 */
func mergePackages(packages as list of list of protobuf.Field) as list of protobuf.Field {
    # where each singular field occurs last, counted over every package
    def last as map of int to int init {};
    def at as int init 0;
    for (def p in $packages) {
        for (def f in $p) {
            if (not lists.contains(REPEATED_REAL_DATA, $f.number)) {
                $last[$f.number] = $at;
            }
            $at = $at + 1;
        }
    }
    def out as list of protobuf.Field init [];
    $at = 0;
    for (def p in $packages) {
        for (def f in $p) {
            if (not maps.has($last, $f.number) or $last[$f.number] == $at) {
                $out[] = $f;
            }
            $at = $at + 1;
        }
    }
    return $out;
}

/**
 * Live data from its merged message.
 *
 * @param m {list of protobuf.Field} every package merged (`mergePackages`)
 * @return {RealData} the reading, scaled
 * @throws {HoymilesError} stage `"decode"` for a mistyped field or a nested
 *   message that is not protobuf
 * @throws {Error} kind `"limit"` past `MAX_FIELDS` fields in one level
 */
func realDataOf(m as list of protobuf.Field) as RealData {
    def tag as int init 0xA211;
    def out as RealData;
    $out.dtuSerial = textOf($tag, $m, 1);
    $out.timestamp = intOf($tag, $m, 2);
    $out.firmware = intOf($tag, $m, 5);
    $out.powerW = scaled(uintOf($tag, $m, 12), 10);
    $out.dailyEnergyWh = uintOf($tag, $m, 13);
    for (def s in messagesOf($tag, $m, 9)) {
        $out.inverters[] = Inverter{
            serial: serialText(intOf($tag, $s, 1)),
            firmware: intOf($tag, $s, 2),
            voltageV: scaled(intOf($tag, $s, 3), 10),
            frequencyHz: scaled(intOf($tag, $s, 4), 100),
            activePowerW: scaled(intOf($tag, $s, 5), 10),
            reactivePowerVar: scaled(intOf($tag, $s, 6), 10),
            currentA: scaled(intOf($tag, $s, 7), 100),
            powerFactor: scaled(intOf($tag, $s, 8), 1000),
            temperatureC: scaled(intOf($tag, $s, 9), 10),
            warnings: intOf($tag, $s, 10),
            linkStatus: intOf($tag, $s, 12),
            powerLimitPct: scaled(intOf($tag, $s, 13), 10)
        };
    }
    for (def pv in messagesOf($tag, $m, 11)) {
        $out.ports[] = PvPort{
            serial: serialText(intOf($tag, $pv, 1)),
            port: intOf($tag, $pv, 2),
            voltageV: scaled(intOf($tag, $pv, 3), 10),
            currentA: scaled(intOf($tag, $pv, 4), 100),
            powerW: scaled(intOf($tag, $pv, 5), 10),
            energyTotalWh: intOf($tag, $pv, 6),
            energyDailyWh: intOf($tag, $pv, 7),
            errorCode: intOf($tag, $pv, 8)
        };
    }
    return $out;
}
