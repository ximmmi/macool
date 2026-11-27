# Contributing to Macool

Thank you for your interest in contributing to **Macool**! Whether you are improving the macOS Swift app, adding support for another BLE thermoelectric cooler, or improving documentation and translations, we appreciate your help.

---

## Development Environment

### macOS App (`app/`)
- **OS:** macOS 14.0+ (Sonoma or newer)
- **Toolchain:** Swift 5.10+ / Xcode 16+ (Xcode 26+ automatically enables macOS 26 Liquid Glass styling)
- **Dependencies:** Zero third-party SwiftPM packages

Run tests and builds from `app/`:

```bash
cd app

# Run unit tests (live AppleSMC hardware assertions skip cleanly in VMs/sandboxes)
swift test

# Release compilation check
swift build -c release

# Package Macool.app into app/build/Macool.app
./Scripts/build_app.sh
```

> **Cross-Xcode SDK Rule:** Any macOS 26 SDK APIs (such as `.glassEffect` or `GlassEffectContainer`) **must** be wrapped in `#if compiler(>=6.2)` alongside `#available(macOS 26.0, *)` with a full macOS 14/15 fallback so GitHub Actions (`macos-15` / Xcode 16) and contributors on older Xcode versions continue to compile cleanly.

### BLE Bench Tooling (`tools/`)

`tools/ble_bench_probe.py` uses inline PEP 723 dependency metadata (`# /// script`) for one-command execution via [`uv`](https://docs.astral.sh/uv/):

```bash
uv run tools/ble_bench_probe.py --help
```

Verify Python syntax before committing changes to `tools/`:

```bash
python3 -m py_compile tools/ble_bench_probe.py
```

---

## Clean-Room BLE Protocol Contribution Rules

To keep Macool legally clean, safe, and sustainable for the open-source community, all protocol and hardware-support contributions **must** follow strict clean-room rules:

1. **No proprietary binaries or decompiled code:** Never commit, paste, or link to vendor APK/IPA files, decompiled or disassembled code (Java, Smali, Objective-C, C, or assembly), internal vendor class/method names, or extracted vendor artwork (PNGs, icons, logos, textures).
2. **Original black-box evidence only:** Document new cooler models using live hardware observations:
   - BLE GATT service/characteristic dumps (e.g., via `tools/ble_bench_probe.py` or a generic BLE scanner).
   - Measured USB-PD wattage/current readings, cold-plate temperature readings, and reproducible command/notification tables.
3. **Strict OTA lockout:** Never implement, expose, or enable writes to Telink OTA or any DFU/bootloader characteristics (such as `...1912`, `...1910`, or `PPlusOTA`). Any PR touching BLE write paths must preserve OTA lockout checks and unit tests.
4. **Privacy sanitization:** Before pasting captures or opening a PR, redact personal CoreBluetooth peripheral UUIDs, serial numbers, hostnames, email addresses, and local absolute filesystem paths.

---

## Submitting a Pull Request

1. Fork the repository and create a descriptive branch (`feat/cooler-6pro-support`, `fix/dew-point-hysteresis`, `docs/protocol-notes`).
2. Keep commits focused and well-scoped; avoid mixing unrelated Swift, tooling, and docs changes in a single PR unless they implement the same feature.
3. Add or update unit tests in `app/Tests/MacoolCoreTests/` for any protocol, thermal control, or dew-point math changes.
4. Run all local verification checks (`swift test`, `swift build -c release`, `python3 -m py_compile tools/ble_bench_probe.py`) before opening the PR.
5. Complete the checklists in the Pull Request template.

By submitting a contribution, you agree that your contributions are licensed under the [MIT License](LICENSE).
