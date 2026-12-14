# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
"""Golden test vectors for @skiffyard/hoymiles.

Drives hoymiles-wifi 0.7.4's own request methods against a fake socket with a
fixed clock and date, so every request frame is exactly what the library sends
(generate_message), and answers each with a reply framed the way a DTU frames
it. Every reply must be accepted by the library's parse_response (the high-level
method returns a message, not None); every corrupted reply must be refused.

All identities are synthetic: the serial numbers and the encRand below belong
to no device.

Run from the repository root, with hoymiles-wifi 0.7.4 installed in a scratch
virtualenv (its dependencies: protobuf, crcmod, cryptography), then write the
overlays' fixture file from the result:

    TZ=UTC <venv>/bin/python -I tools/vectors/gen.py > tools/vectors/vectors.json
    jennifer run tools/vectors/fixture.j
"""

import asyncio
import json
import struct
import sys
import time as _time
from datetime import datetime as _datetime

from crcmod import mkCrcFun
from google.protobuf.json_format import MessageToDict

import hoymiles_wifi.dtu as dtu_mod
from hoymiles_wifi.const import NOT_ENCRYPTED_COMMANDS
from hoymiles_wifi.crypt_util import (
    crypt_data,
    derive_aes_128_key,
    derive_nonce,
)
from hoymiles_wifi.dtu import DTU
from hoymiles_wifi.protobuf import (
    APPHeartbeatPB_pb2,
    APPInfomationData_pb2,
    CommandPB_pb2,
    RealDataNew_pb2,
)

CRC = mkCrcFun(0x18005, rev=True, initCrc=0xFFFF, xorOut=0x0000)

NOW = 1765700000  # 2025-12-14 08:13:20 UTC
NOW_TEXT = "2025-12-14 08:13:20"
ENC_RAND = bytes.fromhex("00112233445566778899aabbccddeeff")
DTU_SERIAL = "4143A0000001"
INVERTER_SERIAL = "116100000001"
INVERTER_SERIAL_INT = int(INVERTER_SERIAL, 16)
DFS_PLAIN = 0x00000108
DFS_ENCRYPTED = DFS_PLAIN | (1 << 25)


class _FixedDatetime(_datetime):
    @classmethod
    def now(cls, tz=None):
        return _datetime(2025, 12, 14, 8, 13, 20)


dtu_mod.datetime = _FixedDatetime
dtu_mod.time.time = lambda: float(NOW)


async def _no_sleep(_):
    return None


dtu_mod.asyncio.sleep = _no_sleep


def reply_tag(request_tag: int) -> int:
    """The reply's command tag: the request's high byte minus one."""
    return ((((request_tag >> 8) - 1) & 0xFF) << 8) | (request_tag & 0xFF)


def frame(tag: int, seq: int, body: bytes, encrypted: bool) -> bytes:
    """A frame as a DTU sends it."""
    tag_bytes = struct.pack(">H", tag)
    if encrypted and tag_bytes not in NOT_ENCRYPTED_COMMANDS:
        sealed = crypt_data(True, ENC_RAND, tag, seq, body)
        crc = CRC(sealed[:-16])
        return b"HM" + tag_bytes + struct.pack(">HHH", seq, crc, len(sealed) - 16 + 10) + sealed
    return b"HM" + tag_bytes + struct.pack(">HHH", seq, CRC(body), len(body) + 10) + body


class FakeDtu:
    """Answers each request with the next scripted reply message."""

    def __init__(self, encrypted: bool):
        self.encrypted = encrypted
        self.script = []
        self.exchanges = []

    async def open_connection(self, host=None, port=None, local_addr=None):
        return _Reader(self), _Writer(self)


class _Writer:
    def __init__(self, fake):
        self.fake = fake

    def write(self, data):
        self.fake.exchanges.append({"request": bytes(data)})

    async def drain(self):
        return None

    def close(self):
        return None

    async def wait_closed(self):
        return None


class _Reader:
    def __init__(self, fake):
        self.fake = fake

    async def read(self, n):
        ex = self.fake.exchanges[-1]
        req = ex["request"]
        tag, seq = struct.unpack(">HH", req[2:6])
        message = self.fake.script.pop(0)
        reply = frame(reply_tag(tag), seq, message.SerializeToString(), self.fake.encrypted)
        ex["reply"] = reply
        ex["reply_message"] = message
        return reply


def app_info(encrypted: bool):
    m = APPInfomationData_pb2.APPInfoDataReqDTO()
    m.dtu_serial_number = DTU_SERIAL
    m.timestamp = NOW + 37
    m.device_number = 1
    m.pv_number = 2
    m.dtu_info.dtu_sw_version = 280
    m.dtu_info.dtu_hw_version = 512
    m.dtu_info.dfs = DFS_ENCRYPTED if encrypted else DFS_PLAIN
    if encrypted:
        m.dtu_info.enc_rand = ENC_RAND
    pv = m.pv_info.add()
    pv.pv_serial_number = INVERTER_SERIAL_INT
    pv.pv_sw_version = 10002
    pv.pv_hw_part_number = 269553664
    pv.pv_hw_version = 256
    return m


def heartbeat():
    m = APPHeartbeatPB_pb2.HBReqDTO()
    m.offset = 28800
    m.time = NOW + 37
    m.csq = -59
    m.dtu_serial_number = DTU_SERIAL
    return m


def real_data(package: int, packages: int):
    m = RealDataNew_pb2.RealDataNewReqDTO()
    m.device_serial_number = DTU_SERIAL
    m.timestamp = NOW + 37
    m.ap = packages
    m.cp = package
    m.firmware_version = 280
    if package == 0:
        s = m.sgs_data.add()
        s.serial_number = INVERTER_SERIAL_INT
        s.firmware_version = 10002
        s.voltage = 2301
        s.frequency = 5000
        s.active_power = 5432
        s.reactive_power = -12
        s.current = 236
        s.power_factor = 998
        s.temperature = 312
        s.warning_number = 0
        s.link_status = 1
        s.power_limit = 1000
        m.dtu_power = 5432
        m.dtu_daily_energy = 1875
        pv = m.pv_data.add()
        pv.serial_number = INVERTER_SERIAL_INT
        pv.port_number = 1
        pv.voltage = 345
        pv.current = 812
        pv.power = 2801
        pv.energy_total = 1234567
        pv.energy_daily = 945
        pv.error_code = 0
    if package == packages - 1:
        pv = m.pv_data.add()
        pv.serial_number = INVERTER_SERIAL_INT
        pv.port_number = 2
        pv.voltage = 338
        pv.current = 795
        pv.power = 2687
        pv.energy_total = 1198765
        pv.energy_daily = 930
        pv.error_code = 0
    return m


def ack(action: int):
    m = CommandPB_pb2.CommandReqDTO()
    m.dtu_sn = DTU_SERIAL
    m.time = NOW + 37
    m.action = action
    m.package_now = 0
    m.err_code = 0
    m.tid = NOW
    return m


def decode_request(raw: bytes, encrypted: bool, factory):
    tag, seq = struct.unpack(">HH", raw[2:6])
    length = struct.unpack(">H", raw[8:10])[0]
    body = raw[10:]
    if encrypted and raw[2:4] not in NOT_ENCRYPTED_COMMANDS:
        assert len(raw) == length + 16
        body = crypt_data(False, ENC_RAND, tag, seq, body)
    else:
        assert len(raw) == length
    return body, factory.FromString(body)


REQUEST_TYPES = {
    0xA301: APPInfomationData_pb2.APPInfoDataResDTO,
    0xA302: APPHeartbeatPB_pb2.HBResDTO,
    0xA311: RealDataNew_pb2.RealDataNewResDTO,
    0xA305: CommandPB_pb2.CommandResDTO,
    0x2305: CommandPB_pb2.CommandResDTO,
}


def as_dict(message):
    return MessageToDict(message, preserving_proto_field_name=True, use_integers_for_enums=True)


async def scenario(encrypted: bool):
    fake = FakeDtu(encrypted)
    dtu_mod.asyncio.open_connection = fake.open_connection
    dtu = DTU("dtu.invalid", is_encrypted=encrypted, enc_rand=ENC_RAND if encrypted else b"")
    steps = []

    async def step(name, call, replies):
        fake.script.extend(replies)
        before = len(fake.exchanges)
        result = await call
        assert result is not None, f"{name}: the library refused the reply"
        steps.append((name, fake.exchanges[before:], as_dict(result)))

    # app info is never encrypted, even on an encrypted DTU
    await step("appInfo", dtu.async_app_information_data(), [app_info(encrypted)])
    if not encrypted:
        # 0xA302 is never encrypted; its reply tag 0xA202 is not in the library's
        # plaintext set, so on an encrypted DTU the library would try to decrypt
        # it. Which is right is a hardware question (D6), so only V00 has one.
        await step("heartbeat", dtu.async_heartbeat(), [heartbeat()])
    await step("realData", dtu.async_get_real_data_new(), [real_data(0, 2), real_data(1, 2)])
    await step("performanceMode", dtu.async_enable_performance_data_mode(), [ack(33)])
    await step("powerLimit", dtu.async_set_power_limit(50), [ack(8)])
    await step("powerLimitTemporary", dtu.async_set_power_limit_temporary(400.25), [ack(211)])
    await step("turnOn", dtu.async_turn_on_inverter(INVERTER_SERIAL), [ack(6)])

    out = []
    for name, exchanges, merged in steps:
        frames = []
        for ex in exchanges:
            req = ex["request"]
            tag = struct.unpack(">H", req[2:4])[0]
            body, decoded = decode_request(req, encrypted, REQUEST_TYPES[tag])
            frames.append(
                {
                    "request": req.hex(),
                    "requestBody": body.hex(),
                    "requestFields": as_dict(decoded),
                    "reply": ex["reply"].hex(),
                    "replyBody": ex["reply_message"].SerializeToString().hex(),
                    "replyFields": as_dict(ex["reply_message"]),
                }
            )
        out.append({"name": name, "frames": frames, "result": merged})
    return out, dtu


def rejected(encrypted: bool):
    """Replies the library must refuse: each comes back as None."""
    dtu = DTU("dtu.invalid", is_encrypted=encrypted, enc_rand=ENC_RAND if encrypted else b"")
    good = frame(0xA211, 7, real_data(0, 1).SerializeToString(), encrypted)
    cases = {
        "short": good[:9],
        "truncated": good[:-1],
        "extraByte": good + b"\x00",
        "badCrc": good[:6] + bytes([good[6] ^ 0x01]) + good[7:],
        "badBody": good[:-17] + bytes([good[-17] ^ 0x01]) + good[-16:]
        if encrypted
        else good[:-1] + bytes([good[-1] ^ 0x80]),
    }
    if encrypted:
        cases["badGcmTag"] = good[:-1] + bytes([good[-1] ^ 0x01])
        # a ciphertext sealed under another sequence than the header names
        other = crypt_data(True, ENC_RAND, 0xA211, 8, real_data(0, 1).SerializeToString())
        cases["wrongSequence"] = (
            b"HM" + struct.pack(">HHHH", 0xA211, 7, CRC(other[:-16]), len(other) - 6) + other
        )
    # the check that catches each: the frame's length, its CRC, or decryption
    stages = {
        "short": "frame",
        "truncated": "frame",
        "extraByte": "frame",
        "badCrc": "crc",
        "badBody": "crc",
        "badGcmTag": "decrypt",
        "wrongSequence": "decrypt",
    }
    out = []
    for name, raw in cases.items():
        parsed = dtu.parse_response(raw, RealDataNew_pb2.RealDataNewReqDTO, False)
        assert parsed is None, f"{name}: accepted"
        out.append({"name": name, "stage": stages[name], "reply": raw.hex()})
    # and the untouched frame is accepted
    assert dtu.parse_response(good, RealDataNew_pb2.RealDataNewReqDTO, False) is not None
    return {"good": good.hex(), "cases": out}


def crypto_vectors():
    out = []
    for tag, seq in ((0xA311, 1), (0xA305, 2), (0xA211, 1), (0xA311, 0xFFFF)):
        out.append(
            {
                "tag": tag,
                "seq": seq,
                "nonce": derive_nonce(ENC_RAND, tag, seq).hex(),
                "aad": struct.pack("<HH", tag, seq).hex(),
            }
        )
    return {"encRand": ENC_RAND.hex(), "key": derive_aes_128_key(ENC_RAND).hex(), "nonces": out}


def crc_vectors():
    samples = [b"123456789", b"", b"HM", bytes(range(256))]
    return [{"data": s.hex(), "crc": CRC(s)} for s in samples]


async def main():
    plain, _ = await scenario(False)
    sealed, _ = await scenario(True)
    doc = {
        "source": "hoymiles-wifi 0.7.4 (MIT), driven by tools/vectors/gen.py",
        "clock": {"unix": NOW, "local": NOW_TEXT, "offset": 28800},
        "identities": {
            "dtuSerial": DTU_SERIAL,
            "inverterSerial": INVERTER_SERIAL,
            "encRand": ENC_RAND.hex(),
            "dfsPlain": DFS_PLAIN,
            "dfsEncrypted": DFS_ENCRYPTED,
        },
        "crc16modbus": crc_vectors(),
        "crypto": crypto_vectors(),
        "plain": plain,
        "encrypted": sealed,
        "rejectedPlain": rejected(False),
        "rejectedEncrypted": rejected(True),
    }
    json.dump(doc, sys.stdout, indent=1, sort_keys=False)
    sys.stdout.write("\n")


asyncio.run(main())
