# Changelog

All notable changes to **Macool** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-11-28

Initial public open-source release of **Macool** — an independent native macOS active-cooling controller for Apple Silicon MacBooks.

### Added

#### macOS Application (`app/`)
- **Native SwiftUI & AppKit App (`Macool`)**: macOS 14+ target (`io.github.ximmmi.macool`), zero third-party SwiftPM dependencies, icon-only `MenuBarExtra` with dynamic Dock icon switching (`.accessory` ↔ `.regular`), interactive procedural PBR SceneKit 3D cooler stage (Carbon Black & Frost White colorways), original SwiftUI vector cooler emblem, Swift Charts telemetry graphs, Login Item (`SMAppService.mainApp`), and Diagnostics console.
- **Auto 8-Stage Thermal Curve**: Customizable 8-stage thermal curve (Idle through 37 W Turbo Diablo) with step-up/step-down hysteresis, minimum dwell time, debounce, post-load soak-back hold, and built-in presets.
- **Manual & Firmware AI Modes**: Manual 9-gear control (`0–8`, wire range `0x28..0x50` including verified 4 W Gear 0), USB-PD-gated 37 W Diablo mode (`fanLimit >= 8`), and onboard Firmware AI PID mode (`0x1018 = 0x01`, ~15–16 °C target).
- **Magnus-Tetens Dew-Point Anti-Condensation Guard**: Live dew-point calculation from ambient presets, custom temperature/relative humidity, or direct `-5 °C` to `35 °C` cold-plate floor slider, featuring caution/trip/lockout states and `<15 °C` low-wattage breeze warm-up with `>5 W` wattage tripwire.
- **Non-Root Thermal Sensors**: Direct 80-byte `AppleSMC` IOKit telemetry with automatic fallback to `IOHIDEventSystemClient` and `ProcessInfo.thermalState`.
- **Hardware Safety Protections**: Strict Telink OTA characteristic lockout (`...1912`/`...1910`, `PPlusOTA`), serialized FIFO BLE WriteWithResponse queue, physical button-stop pause detection (`0x1015[0x05] = 0x7F`), Yield-to-Phone disconnect, and automatic emergency OFF on macOS sleep or app quit.
- **Cross-Xcode Compatibility & Packaging**: `#if compiler(>=6.2)` guards for macOS 26 Liquid Glass APIs, VM/sandbox-safe `XCTSkipIf` handling for live `AppleSMC` tests, and parameterized `app/Scripts/build_app.sh` bundling script.

#### Documentation, Tooling & CI (`docs/`, `tools/`, `.github/`)
- Clean-room technical documentation: BLE GATT wire specification (`docs/protocol.md`), thermal control & anti-condensation physics (`docs/thermal-control.md`), hardware compatibility matrix (`docs/compatibility.md`), and developer guide (`docs/development.md`).
- Standalone Python/Bleak GATT bench probe (`tools/ble_bench_probe.py`) with CLI arguments.
- GitHub Actions workflows for Swift CI (`swift-ci.yml`) and tagged macOS app releases (`release.yml`).

[Unreleased]: https://github.com/ximmmi/macool/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/ximmmi/macool/releases/tag/v1.0.0
