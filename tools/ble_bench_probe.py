#!/usr/bin/env python3
# /// script
# requires-python = ">=3.10"
# dependencies = [
#   "bleak>=0.22",
# ]
# ///
"""
Safe live BLE hardware bench probe for RedMagic Cooler 8 Pro (PA1256 / RM Magcooler 8pro).

Tests performed:
1. Full GATT service/characteristic/property dump (read/write/notify).
2. Initial readbacks (0x1011..0x101F, 0x2A26, 0x2A28).
3. Continuous vs discrete 0x1012 sweep across [46, 48, 50, 52, 55, 58, 61, 64, 70, 80].
4. Optional above-80 probe: [85 (0x55), 100 (0x64)] with >42W / 0x0A alert abort guard.
5. Guarded <46 probe: [44 (0x2C), 40 (0x28)] polled every 0.5s for up to 6s with >15W immediate abort to 0x2E.
6. Diablo mode (0x1017=0x01) 12s peak W & RPM measurement, then 0x1017=0x00.
7. Firmware AI Auto-Temp (0x1018=0x01) 24s live trace logging every 2s.
8. Guaranteed try...finally cleanup: 0x1018=00, 0x1017=00, 0x1012=2E, 0x1011=03 (OFF).

Usage:
    uv run tools/ble_bench_probe.py --output bench_result.json
    uv run tools/ble_bench_probe.py --name "RM Magcooler 8pro" --skip-above-80
"""

import argparse
import asyncio
import json
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Dict, List, Optional

if TYPE_CHECKING:
    from bleak import BleakClient

SVC_CONTROL = "d52082ad-e805-9f97-9d4e-1c682d9c9ce6"
SVC_ADV = "00004a41-0000-1000-8000-00805f9b34fb"
SVC_DEVINFO = "0000180a-0000-1000-8000-00805f9b34fb"

CHAR_1011 = "00001011-0000-1000-8000-00805f9b34fb"  # Power (02 ON / 03 OFF)
CHAR_1012 = "00001012-0000-1000-8000-00805f9b34fb"  # Gear (0x28..0x50)
CHAR_1013 = "00001013-0000-1000-8000-00805f9b34fb"  # RGB
CHAR_1014 = "00001014-0000-1000-8000-00805f9b34fb"  # Temp (Int8 - 6)
CHAR_1015 = "00001015-0000-1000-8000-00805f9b34fb"  # Mux status notify
CHAR_1016 = "00001016-0000-1000-8000-00805f9b34fb"  # Legacy debug logger (never subscribe)
CHAR_1017 = "00001017-0000-1000-8000-00805f9b34fb"  # Diablo overclock
CHAR_1018 = "00001018-0000-1000-8000-00805f9b34fb"  # Firmware AI Auto-Temp
CHAR_1019 = "00001019-0000-1000-8000-00805f9b34fb"  # RPM Notify
CHAR_101A = "0000101a-0000-1000-8000-00805f9b34fb"  # Watts Notify
CHAR_101B = "0000101b-0000-1000-8000-00805f9b34fb"  # Legacy FanLevel
CHAR_101C = "0000101c-0000-1000-8000-00805f9b34fb"  # RPM Read
CHAR_101D = "0000101d-0000-1000-8000-00805f9b34fb"  # Watts Read
CHAR_101F = "0000101f-0000-1000-8000-00805f9b34fb"  # Temp protection
CHAR_2A26 = "00002a26-0000-1000-8000-00805f9b34fb"  # HW rev
CHAR_2A28 = "00002a28-0000-1000-8000-00805f9b34fb"  # SW/FW rev


def decode_plate_c(raw_byte: int) -> int:
    signed = raw_byte - 256 if raw_byte >= 128 else raw_byte
    return signed - 6


def hex_str(data: bytes) -> str:
    return " ".join(f"{b:02X}" for b in data)


@dataclass
class LiveState:
    plate_c: Optional[int] = None
    raw_plate_byte: Optional[int] = None
    rpm: Optional[int] = None
    watts: Optional[int] = None
    fan_limit: Optional[int] = None
    load_state: Optional[int] = None
    alerts: List[dict] = field(default_factory=list)
    notify_counts: Dict[str, int] = field(default_factory=lambda: {"1015": 0, "1019": 0, "101A": 0})
    notify_1015_subtypes: Dict[str, int] = field(default_factory=dict)
    last_1015_frames: Dict[str, str] = field(default_factory=dict)


async def find_cooler(
    target_name: str = "RM Magcooler 8pro",
    target_address: Optional[str] = None,
    timeout: float = 15.0,
):
    from bleak import BleakScanner

    print(
        f"[SCAN] Scanning up to {timeout:.0f}s for {target_name!r} "
        f"(0x4A41 / Mfr 0x08CA 05 08{f', address={target_address}' if target_address else ''})...",
        flush=True,
    )
    found = None
    found_adv = None
    target_name_lower = target_name.strip().lower()
    target_addr_lower = target_address.strip().lower() if target_address else None

    def callback(device, adv_data):
        nonlocal found, found_adv
        if found is not None:
            return
        name = (adv_data.local_name or device.name or "").strip()
        if name.lower() == "pplusota":
            return
        if target_addr_lower is not None:
            if (device.address or "").strip().lower() == target_addr_lower:
                found = device
                found_adv = adv_data
            return
        mfr = adv_data.manufacturer_data or {}
        is_mfr_8pro = False
        if 2250 in mfr and len(mfr[2250]) >= 2:
            payload = mfr[2250]
            if payload[0] == 5 and payload[1] == 8:
                is_mfr_8pro = True
        is_name_match = name.lower() == target_name_lower
        if is_mfr_8pro or is_name_match:
            found = device
            found_adv = adv_data

    scanner = BleakScanner(detection_callback=callback)
    await scanner.start()
    t0 = time.monotonic()
    try:
        while found is None and (time.monotonic() - t0) < timeout:
            await asyncio.sleep(0.2)
    finally:
        await scanner.stop()

    return found, found_adv


async def safe_read(client: "BleakClient", uuid: str) -> Optional[bytes]:
    try:
        val = await client.read_gatt_char(uuid)
        return bytes(val)
    except Exception:
        return None


async def safe_write(client: "BleakClient", uuid: str, data: bytes, post_delay: float = 0.25):
    await client.write_gatt_char(uuid, data, response=True)
    await asyncio.sleep(post_delay)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Safe live BLE hardware bench probe for RedMagic Cooler 8 Pro."
    )
    parser.add_argument(
        "--name",
        default="RM Magcooler 8pro",
        help="Expected BLE advertising name (default: 'RM Magcooler 8pro').",
    )
    parser.add_argument(
        "--address",
        default=None,
        help="Optional BLE peripheral address/UUID to target explicitly.",
    )
    parser.add_argument(
        "--scan-timeout",
        type=float,
        default=15.0,
        help="BLE scan timeout in seconds (default: 15.0).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("ble_bench_probe_result.json"),
        help="JSON output path (default: ./ble_bench_probe_result.json).",
    )
    parser.add_argument(
        "--no-save",
        action="store_true",
        help="Print results to stdout only without writing a JSON file.",
    )
    parser.add_argument(
        "--skip-above-80",
        action="store_true",
        help="Skip probing 0x1012 bytes above 0x50 (80).",
    )
    parser.add_argument(
        "--skip-diablo",
        action="store_true",
        help="Skip 37W Diablo mode (0x1017=0x01) bench probe.",
    )
    return parser.parse_args()


async def run_probe(args: argparse.Namespace):
    try:
        from bleak import BleakClient
    except ImportError:
        print("[ERROR] 'bleak' is required. Run with: uv run tools/ble_bench_probe.py", file=sys.stderr)
        sys.exit(1)

    report = {
        "timestamp": time.strftime("%Y-%m-%d %H:%M:%S %z"),
        "device": {},
        "gatt_table": [],
        "initial_readbacks": {},
        "sweep_0x1012": [],
        "above_80_probe": [],
        "guarded_below_46_probe": [],
        "diablo_probe": {},
        "ai_auto_temp_trace": [],
        "notify_stats": {},
        "alerts": [],
        "cleanup": {},
    }

    device, adv = await find_cooler(
        target_name=args.name,
        target_address=args.address,
        timeout=args.scan_timeout,
    )
    if device is None:
        print(f"[ERROR] Could not find cooler matching {args.name!r} within {args.scan_timeout:.0f}s.", file=sys.stderr)
        sys.exit(2)

    mfr_dump = {str(k): hex_str(bytes(v)) for k, v in (adv.manufacturer_data or {}).items()}
    report["device"] = {
        "name": device.name,
        "local_name": adv.local_name,
        "address": device.address,
        "rssi": adv.rssi,
        "service_uuids": list(adv.service_uuids or []),
        "manufacturer_data": mfr_dump,
    }
    print(f"[FOUND] {device.name} ({device.address}) RSSI={adv.rssi} adv_svcs={adv.service_uuids} mfr={mfr_dump}", flush=True)

    state = LiveState()

    def on_1015(_sender, data: bytearray):
        b = bytes(data)
        state.notify_counts["1015"] += 1
        if not b:
            return
        st = b[0]
        st_hex = f"0x{st:02X}"
        state.notify_1015_subtypes[st_hex] = state.notify_1015_subtypes.get(st_hex, 0) + 1
        state.last_1015_frames[st_hex] = hex_str(b)
        d0 = b[1] if len(b) > 1 else 0
        d1 = b[2] if len(b) > 2 else 0
        d2 = b[3] if len(b) > 3 else 0
        if st == 0x04:
            state.raw_plate_byte = d0
            state.plate_c = decode_plate_c(d0)
        elif st == 0x05:
            state.load_state = d0
            if d0 == 0x7F:
                state.rpm = 0
        elif st == 0x07:
            state.fan_limit = d0
        elif st == 0x08:
            state.rpm = (d0 << 8) | d1
        elif st == 0x09 and d0 <= 50:
            state.watts = d0
        elif st == 0x0A:
            alert = {
                "t": round(time.monotonic(), 2),
                "type": d0,
                "event_id": d1,
                "raw_temp": d2,
                "hex": hex_str(b),
            }
            state.alerts.append(alert)
            print(f"  [ALERT 0x1015 0x0A] {alert}", flush=True)

    def on_1019(_sender, data: bytearray):
        b = bytes(data)
        state.notify_counts["1019"] += 1
        if len(b) >= 2:
            state.rpm = (b[0] << 8) | b[1]

    def on_101a(_sender, data: bytearray):
        b = bytes(data)
        state.notify_counts["101A"] += 1
        if len(b) >= 1 and b[0] <= 50:
            state.watts = b[0]

    async with BleakClient(device, timeout=15.0) as client:
        print(f"[CONNECTED] is_connected={client.is_connected}", flush=True)

        print("\n=== 1. GATT Services & Characteristics ===", flush=True)
        for svc in client.services:
            svc_entry = {"uuid": svc.uuid, "description": svc.description, "characteristics": []}
            print(f"Service {svc.uuid} ({svc.description})", flush=True)
            for ch in svc.characteristics:
                props = list(ch.properties)
                descs = [{"uuid": d.uuid, "handle": d.handle} for d in ch.descriptors]
                ch_entry = {
                    "uuid": ch.uuid,
                    "handle": ch.handle,
                    "properties": props,
                    "descriptors": descs,
                }
                svc_entry["characteristics"].append(ch_entry)
                print(f"  Char {ch.uuid} handle=0x{ch.handle:04X} props={props} descs={[d['uuid'] for d in descs]}", flush=True)
            report["gatt_table"].append(svc_entry)

        for label, uuid, cb in [("1015", CHAR_1015, on_1015), ("1019", CHAR_1019, on_1019), ("101A", CHAR_101A, on_101a)]:
            try:
                await client.start_notify(uuid, cb)
                print(f"[SUBSCRIBED] 0x{label}", flush=True)
                await asyncio.sleep(0.1)
            except Exception as exc:
                print(f"[WARN] Subscribe 0x{label} failed: {exc}", flush=True)

        print("\n=== 2. Initial Readbacks ===", flush=True)
        read_targets = [
            ("1011", CHAR_1011), ("1012", CHAR_1012), ("1013", CHAR_1013),
            ("1014", CHAR_1014), ("1015", CHAR_1015), ("1016", CHAR_1016),
            ("1017", CHAR_1017), ("1018", CHAR_1018), ("1019", CHAR_1019),
            ("101A", CHAR_101A), ("101B", CHAR_101B), ("101C", CHAR_101C),
            ("101D", CHAR_101D), ("101F", CHAR_101F),
            ("2A26", CHAR_2A26), ("2A28", CHAR_2A28),
        ]
        for label, uuid in read_targets:
            val = await safe_read(client, uuid)
            if val is not None:
                entry = {"hex": hex_str(val), "len": len(val)}
                if label in ("2A26", "2A28"):
                    entry["utf8"] = val.decode("utf-8", errors="replace").strip("\x00 ")
                elif label == "1014" and len(val) >= 1:
                    entry["plate_c"] = decode_plate_c(val[0])
                elif label == "101C" and len(val) >= 2:
                    entry["rpm_be"] = (val[0] << 8) | val[1]
                elif label == "101D" and len(val) >= 1:
                    entry["watts"] = val[0]
                report["initial_readbacks"][label] = entry
                print(f"  0x{label}: {entry}", flush=True)
            await asyncio.sleep(0.05)

        async def read_snapshot() -> dict:
            r1012 = await safe_read(client, CHAR_1012)
            r1014 = await safe_read(client, CHAR_1014)
            r101c = await safe_read(client, CHAR_101C)
            r101d = await safe_read(client, CHAR_101D)
            r1017 = await safe_read(client, CHAR_1017)
            r1018 = await safe_read(client, CHAR_1018)
            plate_c = decode_plate_c(r1014[0]) if r1014 else state.plate_c
            rpm = ((r101c[0] << 8) | r101c[1]) if (r101c and len(r101c) >= 2) else state.rpm
            watts = r101d[0] if (r101d and len(r101d) >= 1) else state.watts
            return {
                "read_1012_hex": hex_str(r1012) if r1012 else None,
                "read_1012_dec": r1012[0] if r1012 else None,
                "plate_c": plate_c,
                "rpm": rpm,
                "watts": watts,
                "notify_rpm": state.rpm,
                "notify_watts": state.watts,
                "notify_plate_c": state.plate_c,
                "read_1017": r1017[0] if r1017 else None,
                "read_1018": r1018[0] if r1018 else None,
                "fan_limit": state.fan_limit,
                "load_state": f"0x{state.load_state:02X}" if state.load_state is not None else None,
            }

        try:
            print("\n=== 3. Continuous vs Discrete 0x1012 Sweep (46..80) ===", flush=True)
            await safe_write(client, CHAR_1018, bytes([0x00]), post_delay=0.25)
            await safe_write(client, CHAR_1017, bytes([0x00]), post_delay=0.25)
            await safe_write(client, CHAR_1011, bytes([0x02]), post_delay=0.30)

            for val in [46, 48, 50, 52, 55, 58, 61, 64, 70, 80]:
                await safe_write(client, CHAR_1012, bytes([val]), post_delay=0.25)
                samples = []
                for sec in range(9):
                    await asyncio.sleep(1.0)
                    if sec in (4, 8):
                        samples.append(await read_snapshot())
                settled = samples[-1]
                report["sweep_0x1012"].append({
                    "write_dec": val,
                    "write_hex": f"0x{val:02X}",
                    "t5s": samples[0],
                    "settled_9s": settled,
                })
                print(
                    f"  write 0x{val:02X} ({val:2d}) -> read_1012={settled['read_1012_hex']} "
                    f"| W={settled['watts']}W (ntf {settled['notify_watts']}W) "
                    f"| RPM={settled['rpm']} (ntf {settled['notify_rpm']}) "
                    f"| Plate={settled['plate_c']}°C",
                    flush=True,
                )

            if not args.skip_above_80:
                print("\n=== 4. Above-80 Probe (0x55=85, 0x64=100) ===", flush=True)
                for val in [85, 100]:
                    alert_count_before = len(state.alerts)
                    await safe_write(client, CHAR_1012, bytes([val]), post_delay=0.25)
                    aborted = False
                    peak_w = 0
                    peak_rpm = 0
                    last_snap = None
                    for _ in range(16):
                        await asyncio.sleep(0.5)
                        snap = await read_snapshot()
                        last_snap = snap
                        w = snap["watts"] or 0
                        r = snap["rpm"] or 0
                        peak_w = max(peak_w, w)
                        peak_rpm = max(peak_rpm, r)
                        if w > 42 or len(state.alerts) > alert_count_before:
                            aborted = True
                            await safe_write(client, CHAR_1012, bytes([0x2E]), post_delay=0.25)
                            break
                    report["above_80_probe"].append({
                        "write_dec": val,
                        "write_hex": f"0x{val:02X}",
                        "aborted": aborted,
                        "peak_watts": peak_w,
                        "peak_rpm": peak_rpm,
                        "final": last_snap,
                    })
                    print(
                        f"  write 0x{val:02X} ({val:3d}) -> read_1012={last_snap['read_1012_hex']} "
                        f"| peakW={peak_w}W finalW={last_snap['watts']}W | peakRPM={peak_rpm} finalRPM={last_snap['rpm']} "
                        f"| Plate={last_snap['plate_c']}°C | aborted={aborted}",
                        flush=True,
                    )

            print("\n=== 5. Guarded <46 Probe (0x2C=44, 0x28=40) ===", flush=True)
            await safe_write(client, CHAR_1012, bytes([0x2E]), post_delay=0.25)
            print("  Settling at safe baseline 0x2E (9W) for 8s...", flush=True)
            await asyncio.sleep(8.0)
            baseline = await read_snapshot()
            print(f"  Baseline @ 0x2E: W={baseline['watts']}W RPM={baseline['rpm']} Plate={baseline['plate_c']}°C", flush=True)

            for val in [44, 40]:
                await safe_write(client, CHAR_1012, bytes([val]), post_delay=0.25)
                trace = []
                overdrive = False
                peak_w = 0
                peak_rpm = 0
                t_start = time.monotonic()
                for _ in range(12):
                    await asyncio.sleep(0.5)
                    snap = await read_snapshot()
                    w = snap["watts"] or 0
                    r = snap["rpm"] or 0
                    peak_w = max(peak_w, w)
                    peak_rpm = max(peak_rpm, r)
                    trace.append({
                        "t": round(time.monotonic() - t_start, 2),
                        "watts": w,
                        "rpm": r,
                        "plate_c": snap["plate_c"],
                        "read_1012": snap["read_1012_hex"],
                    })
                    if w > 15:
                        overdrive = True
                        print(
                            f"  [ABORT OVERDRIVE_BUG] 0x{val:02X} hit {w}W (>15W) at t={trace[-1]['t']}s -> reverting to 0x2E!",
                            flush=True,
                        )
                        await safe_write(client, CHAR_1012, bytes([0x2E]), post_delay=0.25)
                        await asyncio.sleep(5.0)
                        break
                entry = {
                    "write_dec": val,
                    "write_hex": f"0x{val:02X}",
                    "verdict": "OVERDRIVE_BUG" if overdrive else "SAFE_LOW_POWER",
                    "peak_watts": peak_w,
                    "peak_rpm": peak_rpm,
                    "trace": trace,
                }
                report["guarded_below_46_probe"].append(entry)
                print(
                    f"  probe 0x{val:02X} ({val}) -> verdict={entry['verdict']} "
                    f"| peakW={peak_w}W | peakRPM={peak_rpm} | last={trace[-1]}",
                    flush=True,
                )
                if not overdrive:
                    await safe_write(client, CHAR_1012, bytes([0x2E]), post_delay=0.25)
                    await asyncio.sleep(3.0)

            if not args.skip_diablo:
                print("\n=== 6. Diablo Mode (0x1017 = 0x01) 12s Peak Measurement ===", flush=True)
                await safe_write(client, CHAR_1012, bytes([0x50]), post_delay=0.25)
                await safe_write(client, CHAR_1017, bytes([0x01]), post_delay=0.25)
                diablo_trace = []
                peak_w = 0
                peak_rpm = 0
                for sec in range(1, 13):
                    await asyncio.sleep(1.0)
                    snap = await read_snapshot()
                    w = snap["watts"] or 0
                    r = snap["rpm"] or 0
                    peak_w = max(peak_w, w)
                    peak_rpm = max(peak_rpm, r)
                    diablo_trace.append({
                        "t": sec,
                        "watts": w,
                        "rpm": r,
                        "plate_c": snap["plate_c"],
                        "read_1012": snap["read_1012_hex"],
                        "read_1017": snap["read_1017"],
                    })
                    if sec in (3, 6, 9, 12):
                        print(
                            f"  Diablo t={sec:2d}s | W={w}W | RPM={r} | Plate={snap['plate_c']}°C | 1012={snap['read_1012_hex']}",
                            flush=True,
                        )
                report["diablo_probe"] = {
                    "peak_watts": peak_w,
                    "peak_rpm": peak_rpm,
                    "fan_limit": state.fan_limit,
                    "trace": diablo_trace,
                }
                await safe_write(client, CHAR_1017, bytes([0x00]), post_delay=0.30)

            print("\n=== 7. Firmware AI Auto-Temp (0x1018 = 0x01) 24s Live Trace ===", flush=True)
            await safe_write(client, CHAR_1012, bytes([0x2E]), post_delay=0.25)
            await asyncio.sleep(4.0)
            pre_ai = await read_snapshot()
            print(
                f"  Pre-AI (0x2E): W={pre_ai['watts']}W RPM={pre_ai['rpm']} Plate={pre_ai['plate_c']}°C 1012={pre_ai['read_1012_hex']}",
                flush=True,
            )

            await safe_write(client, CHAR_1018, bytes([0x01]), post_delay=0.25)
            t_ai_start = time.monotonic()
            for step in range(13):
                if step > 0:
                    await asyncio.sleep(2.0)
                snap = await read_snapshot()
                row = {
                    "t": round(time.monotonic() - t_ai_start, 1),
                    "plate_c": snap["plate_c"],
                    "watts": snap["watts"],
                    "rpm": snap["rpm"],
                    "read_1012_hex": snap["read_1012_hex"],
                    "read_1012_dec": snap["read_1012_dec"],
                    "read_1018": snap["read_1018"],
                    "read_1017": snap["read_1017"],
                    "load_state": snap["load_state"],
                }
                report["ai_auto_temp_trace"].append(row)
                print(
                    f"  AI t={row['t']:4.1f}s | Plate={row['plate_c']}°C | W={row['watts']}W | RPM={row['rpm']} "
                    f"| 1012={row['read_1012_hex']} ({row['read_1012_dec']}) | 1018={row['read_1018']}",
                    flush=True,
                )

        finally:
            print("\n=== 8. Guaranteed Safety Cleanup (AI=0, Diablo=0, Gear=0x2E, Power=0x03 OFF) ===", flush=True)
            cleanup_ok = True
            for label, uuid, val in [
                ("1018=00", CHAR_1018, bytes([0x00])),
                ("1017=00", CHAR_1017, bytes([0x00])),
                ("1012=2E", CHAR_1012, bytes([0x2E])),
                ("1011=03", CHAR_1011, bytes([0x03])),
            ]:
                try:
                    await safe_write(client, uuid, val, post_delay=0.25)
                    print(f"  [CLEANUP] wrote {label}", flush=True)
                except Exception as exc:
                    cleanup_ok = False
                    print(f"  [CLEANUP ERROR] {label}: {exc}", flush=True)
            await asyncio.sleep(1.0)
            after_off = await read_snapshot()
            report["cleanup"] = {"ok": cleanup_ok, "post_off_snapshot": after_off}
            print(
                f"  [POST-OFF] W={after_off['watts']}W RPM={after_off['rpm']} load={after_off['load_state']}",
                flush=True,
            )

            for uuid in (CHAR_1015, CHAR_1019, CHAR_101A):
                try:
                    await client.stop_notify(uuid)
                except Exception:
                    pass

    report["notify_stats"] = {
        "counts": state.notify_counts,
        "1015_subtypes": state.notify_1015_subtypes,
        "last_1015_frames": state.last_1015_frames,
    }
    report["alerts"] = state.alerts

    if not args.no_save:
        out_path: Path = args.output.expanduser().resolve()
        out_path.parent.mkdir(parents=True, exist_ok=True)
        with out_path.open("w", encoding="utf-8") as handle:
            json.dump(report, handle, indent=2, ensure_ascii=False)
        print(f"\n[DONE] Saved JSON results to {out_path}", flush=True)


def main():
    args = parse_args()
    asyncio.run(run_probe(args))


if __name__ == "__main__":
    main()
