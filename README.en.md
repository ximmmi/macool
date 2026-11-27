<div align="center">

# Macool

**Native macOS active thermoelectric (TEC) cooling controller for Apple Silicon MacBooks**

[![简体中文](https://img.shields.io/badge/语言-简体中文-2563EB?style=flat-square)](README.md)
[![English](https://img.shields.io/badge/Lang-English-111827?style=flat-square)](README.en.md)

[![Swift CI](https://github.com/ximmmi/macool/actions/workflows/swift-ci.yml/badge.svg)](https://github.com/ximmmi/macool/actions/workflows/swift-ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-2563EB.svg)](LICENSE)

</div>

---

## Overview

**Macool** is an independent, open-source native macOS active-cooling controller for Apple Silicon MacBooks:

1. **Native macOS control app (`app/`)** built with SwiftUI, AppKit, CoreBluetooth, and non-root `AppleSMC` — zero third-party SwiftPM dependencies, currently supporting the **RedMagic Cooler 8 Pro** (`PA1256` / `RM Magcooler 8pro`, up to 37 W USB-PD TEC).
2. **Active anti-condensation protection** using Magnus-Tetens dew-point physics so sub-ambient Peltier cooling stays safely above ambient condensation thresholds.

---

## Features

- **Auto 8-Stage Thermal Curve** — Customizable 8-stage fan/TEC curve (Idle through 37 W Turbo Diablo) with step-up/step-down hysteresis, minimum dwell time, debounce filtering, post-load soak-back hold, and built-in thermal presets.
- **Manual 9-Gear & USB-PD-Gated 37 W Diablo Mode** — Direct manual control across Gears `0–8` (wire range `0x28..0x50`, including bench-verified ultra-low 4 W Gear 0) plus 37 W Diablo mode automatically gated on live USB-PD negotiation (`fanLimit >= 8`).
- **Firmware AI PID Mode** — Native toggle for the cooler's onboard ~15–16 °C PID regulation loop (`0x1018 = 0x01`).
- **Magnus-Tetens Dew-Point Anti-Condensation Guard** — Computes real-time dew point from room presets, custom ambient temperature + relative humidity, or a direct `-5 °C` to `35 °C` cold-plate floor slider, enforcing caution/trip/lockout states and a `<15 °C` low-wattage (`1–2 W`) breeze warm-up with a `>5 W` wattage tripwire.
- **Non-Root AppleSMC + IOHID Thermal Telemetry** — Reads Apple Silicon SoC and thermal sensors directly via the 80-byte `AppleSMC` IOKit ABI with automatic fallback to `IOHIDEventSystemClient` and `ProcessInfo.thermalState` — no `sudo` or kernel extensions required.
- **Native macOS UX & Procedural 3D Cooler Stage** — Icon-only `MenuBarExtra` paired with dynamic Dock switching (`.accessory` ↔ `.regular`), interactive procedural PBR SceneKit 3D cooler viewport (Carbon Black & Frost White colorways), original SwiftUI vector cooler emblem, runtime-compiled Metal optical lens effects, and Swift Charts live telemetry.
- **Strict Telink OTA Lockout** — Hard-blocks all writes to Telink OTA/DFU characteristics (`...1912`/`...1910`, `PPlusOTA`) to eliminate any risk of accidental firmware corruption or bricking.
- **Yield-to-Phone & Fail-Safe Lifecycle Shutdown** — One-click **Yield-to-Phone** release for seamless switching back to mobile apps, physical button-stop pause detection (`0x1015[0x05] = 0x7F`), and automatic emergency OFF on macOS sleep or app quit.

---

## Build & Run

### Prerequisites
- **macOS 14.0 (Sonoma)** or later (Apple Silicon recommended)
- **Xcode 16+ / Swift 5.10+** (Xcode 26+ automatically unlocks macOS 26 Liquid Glass styling)
- Supported BLE cooler connected to a USB-PD power adapter (≥45 W recommended for 37 W Diablo mode)

### Run Tests
```bash
cd app
swift test
```

### Build & Launch `Macool.app`
```bash
cd app
./Scripts/build_app.sh
open build/Macool.app
```

You can also customize build metadata or signing identity via environment variables:

```bash
cd app
VERSION=1.0.0 BUILD_NUMBER=1 SIGNING_IDENTITY="-" ./Scripts/build_app.sh
```

### Permissions & Why App Sandbox Is Disabled
- **Bluetooth Permission:** On first launch, macOS requests Bluetooth access (`NSBluetoothAlwaysUsageDescription`) so Macool can discover and communicate with supported BLE coolers over CoreBluetooth.
- **No App Sandbox (Intentional):** Macool is built without macOS App Sandbox because Apple's sandbox blocks direct user-space access to the `AppleSMC` IOKit service (`SMCKeyData` 80-byte ABI) and `IOHID` thermal sensors. Disabling the sandbox allows Macool to read accurate Apple Silicon temperatures **without `sudo` or root privileges**. Macool includes zero third-party dependencies and makes zero outbound network connections.

---

## Repository Structure

```text
macool/
├── app/                         # Native macOS SwiftPM app (MacoolCore, Macool, MacoolCoreTests)
├── docs/                        # Clean-room BLE protocol, thermal physics, compatibility & dev docs
├── tools/                       # Standalone Python/Bleak GATT bench probe (ble_bench_probe.py)
├── .github/                     # Swift CI, tagged Release automation & issue/PR templates
├── README.md                    # Simplified Chinese README (default)
└── README.en.md                 # English README
```

---

## Documentation & Tools

- **[BLE Protocol Specification (`docs/protocol.md`)](docs/protocol.md)** — Clean-room RedMagic Cooler 8 Pro GATT services, command bytes, notification frames, USB-PD power gating, and Telink OTA lockout boundaries.
- **[Thermal Control & Anti-Condensation (`docs/thermal-control.md`)](docs/thermal-control.md)** — AppleSMC 80-byte ABI, IOHID fallback architecture, Magnus-Tetens dew-point math, hysteresis, dwell, and soak-back design.
- **[Hardware Compatibility (`docs/compatibility.md`)](docs/compatibility.md)** — Verified coolers, roadmap models, tested Macs, and USB-PD charger requirements.
- **[Development Guide (`docs/development.md`)](docs/development.md)** — Source build tips, cross-Xcode macOS 26 SDK compatibility, and BLE hardware bench probing.
- **[BLE Bench Probe (`tools/ble_bench_probe.py`)](tools/ble_bench_probe.py)** — Standalone Python/Bleak CLI utility for GATT inspection and controlled hardware characterization.

---

## License

Macool is open-source software licensed under the **[MIT License](LICENSE)**.

---

## Safety & Legal Disclaimer

> [!WARNING]
> **Thermal & Condensation Risk:** Active thermoelectric (Peltier/TEC) coolers can chill aluminum enclosures below ambient dew point, creating internal moisture condensation that may permanently damage electronics. Always configure accurate ambient temperature and relative humidity in **Dew-Point Guard**, avoid unattended sub-ambient operation in humid rooms, keep the hot-side exhaust fan unobstructed, and use a properly rated USB-PD charger. You build and operate this software with active cooling hardware entirely at your own risk.

> [!NOTE]
> **Trademark & Non-Affiliation Notice:** **Macool** is an independent, unofficial open-source project and is **not affiliated with, endorsed by, or sponsored by Nubia Technology Co., Ltd. / RedMagic or Apple Inc.** All trademarks, product names, and model designations belong to their respective owners and are referenced solely for hardware compatibility identification.
