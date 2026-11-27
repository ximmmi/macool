## Summary

<!-- Briefly describe what this PR changes and why. -->

Closes #

## Type of Change

- [ ] Bug fix (non-breaking change fixing an issue)
- [ ] New feature (non-breaking change adding functionality)
- [ ] Documentation or localization update (`docs/`, `README*`)
- [ ] Build, CI, or tooling improvement (`.github/`, `tools/`)

## Verification

- [ ] `cd app && swift test` passes
- [ ] `cd app && swift build -c release` succeeds with 0 warnings
- [ ] Any macOS 26 SDK APIs are wrapped in `#if compiler(>=6.2)` + `#available(macOS 26.0, *)` with macOS 14/15 fallbacks
- [ ] Python tooling script passes `python3 -m py_compile tools/ble_bench_probe.py` (if touched)

## Clean-Room, Safety & Privacy Checklist

- [ ] **Clean-room compliance:** No proprietary vendor APKs, decompiled/disassembled code, or copyrighted vendor images/logos were added or referenced
- [ ] **Telink OTA lockout intact:** No BLE code enables writes to Telink OTA or bootloader characteristics (`...1912`/`...1910`, `PPlusOTA`)
- [ ] **Zero PII / local paths:** No absolute local filesystem paths, personal usernames, personal emails, device SKUs, or personal CoreBluetooth peripheral UUIDs exist in diffs
- [ ] **Licensing:** Contributions align with the MIT License (`LICENSE`)
