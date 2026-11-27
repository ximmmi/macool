# Development Guide

This guide covers building and testing **Macool** from source, understanding macOS 26+ Liquid Glass SDK linking, and using the BLE bench probe.

---

## 1. Prerequisites

- **macOS 14.0+** with **Swift 5.10+** / **Xcode 16+** (Xcode 26+ / macOS 26+ SDK unlocks native Liquid Glass rendering).
- Optional: [`uv`](https://docs.astral.sh/uv/) (Python 3.10+) for running the BLE hardware probe.

---

## 2. Building, Testing & Packaging the macOS App

The Swift Package lives under [`app/`](../app/Package.swift) with zero third-party SwiftPM dependencies (`MacoolCore` library, `Macool` app executable, `MacoolCoreTests` test target).

```bash
# Run unit tests (40+ tests covering BLE codecs, dew-point math, control FSM, perf)
cd app
swift test

# Build release binary
swift build -c release

# Package Macool.app with ad-hoc TCC-preserving signature
./Scripts/build_app.sh
```

### Build & Environment Notes
- **Non-Root `AppleSMC` & App Sandbox:** Macool intentionally ships **without** App Sandbox entitlements so `IOServiceOpen("AppleSMC")` can read Apple Silicon die temperatures without `sudo`.
- **CI / Virtual Machine Tests:** GitHub Actions macOS runners and sandboxed environments do not expose the physical `AppleSMC` IOKit service. Live SMC hardware tests use `XCTSkipIf(smc == nil, ...)` so `swift test` passes cleanly on CI while exercising full SMC verification on bare-metal Apple Silicon Macs.
- **Persistent Bluetooth TCC Permissions Across Rebuilds:** `app/Scripts/build_app.sh` signs `Macool.app` with an explicit designated requirement (`--requirements "=designated => identifier \"$BUNDLE_ID\""`), preventing macOS from invalidating Bluetooth permissions every time you recompile locally.

---

## 3. macOS 26+ Liquid Glass & SwiftPM `LC_BUILD_VERSION` Note

When compiling a SwiftPM executable targeting `.macOS(.v14)` on macOS 26+ (Tahoe), SwiftPM stamps Mach-O `LC_BUILD_VERSION.sdk` to `14.0` (matching `minos`) by default. At launch, AppKit and SwiftUI inspect `dyld_get_program_sdk_version()` and drop any binary with `sdk < 26.0` into **Design Compatibility Mode** — disabling native macOS 26 Liquid Glass materials, sidebar chrome, and refractive controls.

`app/Scripts/build_app.sh` solves this cleanly while keeping full macOS 14 backwards compatibility:

```bash
SDK_VER="$(xcrun --show-sdk-version)"
swift build -c release \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "${SDK_VER}"
```

- **Result:** `otool -l` reports `minos 14.0` and `sdk 26.x+`, enabling native Liquid Glass on macOS 26+ while still launching cleanly on macOS 14–25.
- **Cross-Xcode Compatibility:** Every macOS 26 Liquid Glass API (`glassEffect`, `GlassEffectContainer`, etc.) is guarded with both `#if compiler(>=6.2)` and `#available(macOS 26.0, *)` so the project compiles cleanly on Xcode 16 / `macos-15` CI runners as well as newer SDKs.

---

## 4. Hardware BLE Bench Probe (`tools/ble_bench_probe.py`)

To characterize a new firmware revision or contribute support for another cooler model (e.g., 6 Pro, 6 Pro+, 5 Pro):

1. Disconnect any running Macool instance or phone companion app (the cooler allows only one BLE central).
2. Run the bench probe tool with `uv` (see `--help` for safe flags and output paths):
   ```bash
   uv run tools/ble_bench_probe.py --help
   ```
3. Syntax-check the script locally (same check run in CI):
   ```bash
   python3 -m py_compile tools/ble_bench_probe.py
   ```
4. Before opening a PR with new protocol findings:
   - Redact any personal CoreBluetooth peripheral UUIDs, local paths, or serial numbers from probe logs.
   - Follow clean-room documentation rules in [`CONTRIBUTING.md`](../CONTRIBUTING.md): **do not commit proprietary APKs, extracted vendor artwork, or decompiled proprietary source code**.
