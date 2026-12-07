#!/usr/bin/env python3
"""
Decode Circle CGM BLE frames (what the sensor actually sends).

Usage:
  python decode_sensor_frame.py "aa 12 b0 09 4a 16 6b 0b 00 34 0a 46 01 08 04 00 00 24"
  python decode_sensor_frame.py --watch   # paste many lines / flutter log; Ctrl+C to stop
  Get-Content flutter.log -Wait | python decode_sensor_frame.py --watch

Understands:
  0xB0  live measure report (device -> phone, ~1/min)
  0xD4  single-frame read response
  0xD3  multi-frame backfill
  0xE3  latest SN / measuring status
  0xF1  flash full
  Other CMD: prints head/len/cmd/hex only
"""

from __future__ import annotations

import argparse
import re
import sys
from datetime import datetime, timezone

CMD_NAMES = {
    0xB0: "LIVE 0xB0 measure report",
    0xD4: "READ 0xD4 single frame",
    0xD3: "READ 0xD3 multi frame",
    0xE3: "STATUS 0xE3 latest SN",
    0xE1: "INFO 0xE1 voltage",
    0xE5: "INFO 0xE5 reset",
    0xE7: "INFO 0xE7 version",
    0xD1: "CMD 0xD1 start measure",
    0xC4: "CMD 0xC4 measure params",
    0xC0: "CMD 0xC0 hall",
    0xF1: "ALERT 0xF1 flash full",
}

HEX_RE = re.compile(r"(?:0x)?([0-9a-fA-F]{2})")
# flutter: CGM_RX receiveCGMraw data(0xB0,18byte): aa 12 b0 ...
LOG_HEX_RE = re.compile(
    r"(?:receiveCGMraw data\([^)]+\):\s*|raw data[^:]*:\s*)?"
    r"((?:[0-9a-fA-F]{2}[\s:,-]*){4,})",
    re.I,
)


def parse_hex(text: str) -> bytes:
    found = HEX_RE.findall(text)
    if not found:
        raise ValueError("No hex bytes found")
    return bytes(int(h, 16) for h in found)


def checksum_ok(frame: bytes) -> bool:
    if len(frame) < 4:
        return False
    body = frame[:-1]
    cs = (-sum(body)) & 0xFF
    return cs == frame[-1]


def u16(b: bytes, o: int) -> int:
    return b[o] | (b[o + 1] << 8)


def i16(b: bytes, o: int) -> int:
    v = u16(b, o)
    return v - 0x10000 if v >= 0x8000 else v


def u32(b: bytes, o: int) -> int:
    return b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)


def record_from_14(payload: bytes, o: int = 0) -> dict:
    ts = u32(payload, o)
    seq = u16(payload, o + 4)
    voltage = u16(payload, o + 6) / 1000.0
    temperature = i16(payload, o + 8) / 10.0
    we1_na = i16(payload, o + 10) / 100.0
    lactate = i16(payload, o + 12) / 100.0
    try:
        # Device clock is often relative/epoch seconds; show both raw + UTC guess.
        wall = datetime.fromtimestamp(ts, tz=timezone.utc).isoformat()
    except (OSError, OverflowError, ValueError):
        wall = "n/a"
    return {
        "seq": seq,
        "timestampSec": ts,
        "timestampUtcGuess": wall,
        "voltageV": round(voltage, 3),
        "temperatureC": round(temperature, 1),
        "WE1_nA": round(we1_na, 2),
        "lactate": round(lactate, 2),
    }


def decode_frame(frame: bytes) -> str:
    lines: list[str] = []
    if len(frame) < 4:
        return f"Too short ({len(frame)} bytes): {frame.hex(' ')}"

    head, length, cmd = frame[0], frame[1], frame[2]
    name = CMD_NAMES.get(cmd, f"UNKNOWN 0x{cmd:02X}")
    lines.append("=" * 60)
    lines.append(f"HEX: {frame.hex(' ')}")
    lines.append(
        f"head=0x{head:02X} len={length} (actual={len(frame)}) "
        f"cmd=0x{cmd:02X} ({name})"
    )
    lines.append(f"checksum={'OK' if checksum_ok(frame) else 'FAIL'}")

    payload = frame[3:-1] if len(frame) > 4 else b""

    if cmd == 0xB0:
        # Live report: AA LEN B0 + 14-byte record + CS  (or payload layout)
        if len(payload) >= 14:
            rec = record_from_14(payload, 0)
            lines.append(">>> SENSOR LIVE VALUE")
            for k, v in rec.items():
                lines.append(f"  {k}: {v}")
        else:
            lines.append(f"  payload too short: {payload.hex(' ')}")

    elif cmd == 0xD4:
        if len(payload) >= 14:
            rec = record_from_14(payload, 0)
            lines.append(">>> SENSOR SINGLE-FRAME VALUE (0xD4)")
            for k, v in rec.items():
                lines.append(f"  {k}: {v}")
        else:
            lines.append(f"  payload: {payload.hex(' ')}")

    elif cmd == 0xD3:
        n = len(payload) // 14
        lines.append(f">>> BACKFILL records: {n}")
        for i in range(n):
            rec = record_from_14(payload, i * 14)
            lines.append(
                f"  [{i}] seq={rec['seq']} WE1={rec['WE1_nA']}nA "
                f"V={rec['voltageV']} T={rec['temperatureC']}C ts={rec['timestampSec']}"
            )

    elif cmd == 0xE3:
        if len(payload) >= 7:
            measuring = payload[0] == 0x01
            measured_sec = u32(payload, 1)
            latest_sn = u16(payload, 5)
            lines.append(">>> STATUS 0xE3")
            lines.append(f"  measuring: {measuring}")
            lines.append(f"  measuredSec: {measured_sec}")
            lines.append(f"  latestSn: {latest_sn}")
        else:
            lines.append(f"  payload: {payload.hex(' ')}")

    elif cmd == 0xF1:
        full = bool(payload) and payload[0] == 0x44
        lines.append(f">>> FLASH FULL flag={full} payload={payload.hex(' ')}")

    else:
        lines.append(f"  payload ({len(payload)}B): {payload.hex(' ') or '(empty)'}")

    return "\n".join(lines)


def extract_frames_from_text(text: str) -> list[bytes]:
    frames: list[bytes] = []
    # Prefer CGM_RX style lines
    for m in LOG_HEX_RE.finditer(text):
        try:
            frames.append(parse_hex(m.group(1)))
        except ValueError:
            continue
    if frames:
        return frames
    # Whole text as one hex blob
    try:
        frames.append(parse_hex(text))
    except ValueError:
        pass
    return frames


def main() -> int:
    ap = argparse.ArgumentParser(description="Decode CGM sensor BLE frames")
    ap.add_argument("hex", nargs="*", help="Hex bytes (or omit for --watch / stdin)")
    ap.add_argument(
        "--watch",
        action="store_true",
        help="Read lines from stdin (paste flutter logs)",
    )
    args = ap.parse_args()

    if args.watch or (not args.hex and not sys.stdin.isatty()):
        print("Watching for sensor frames (Ctrl+C to stop)…", file=sys.stderr)
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            if "CGM_RX" not in line and "0xb0" not in line.lower() and "aa " not in line.lower():
                # still try if it looks like hex
                if not re.search(r"[0-9a-fA-F]{2}(\s+[0-9a-fA-F]{2}){5,}", line):
                    continue
            for frame in extract_frames_from_text(line):
                print(decode_frame(frame))
                print()
        return 0

    text = " ".join(args.hex) if args.hex else ""
    if not text:
        ap.print_help()
        print(
            "\nExample from your log:\n"
            '  python tools/decode_sensor_frame.py '
            '"aa 12 b0 09 4a 16 6b 0b 00 34 0a 46 01 08 04 00 00 24"',
            file=sys.stderr,
        )
        return 2

    frames = extract_frames_from_text(text)
    if not frames:
        print("Could not parse hex.", file=sys.stderr)
        return 1
    for frame in frames:
        print(decode_frame(frame))
        print()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
