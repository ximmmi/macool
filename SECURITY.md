# Security & Hardware Safety Policy

## Supported Versions

| Version | Supported |
| :--- | :---: |
| `1.x` | Yes |

---

## Reporting a Vulnerability

If you discover a security vulnerability or a critical hardware safety bug in **Macool**, please report it responsibly rather than opening a public GitHub issue:

- **Preferred method:** Use [GitHub Private Vulnerability Reporting](https://github.com/ximmmi/macool/security/advisories/new) on this repository.
- **What to include:**
  - Affected Macool version / commit SHA, macOS version, and cooler model/firmware (`0x2A28`).
  - Clear reproduction steps or proof-of-concept.
  - Potential impact (security, privacy, thermal/condensation risk, or unintended BLE write).
- **Response target:** We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.

---

## Hardware Safety & Anti-Condensation Policy

Macool controls active thermoelectric (Peltier/TEC) cooling hardware capable of drawing up to 37 W and chilling surfaces significantly below ambient temperature. Bugs that bypass thermal or electrical safeguards are treated with the same priority as security vulnerabilities:

- **Dew-Point Anti-Condensation Guard:** Macool uses the Magnus-Tetens formula to keep the cold plate above the calculated ambient dew point, enforcing caution, trip, lockout, and low-wattage (`<15 °C`, `1–2 W`) warm-up states with a `>5 W` power tripwire. Any bug that allows sub-dew-point runaway cooling while Dew-Point Guard is enabled should be reported immediately.
- **Overdrive & USB-PD Power Clamping:** Safe manual gear bytes are clamped to the bench-verified `0x28..0x50` range (Gears `0–8`), and 37 W Diablo mode is strictly gated on live USB-PD negotiation (`fanLimit >= 8`).
- **Fail-Safe Shutdown:** Macool issues emergency OFF commands on macOS system sleep, app termination, and physical cooler button-stop events (`0x1015[0x05] = 0x7F`).

> **User Responsibility:** Software safeguards cannot substitute for physical inspection. Never leave a TEC cooler running unattended in high-humidity environments, verify ambient temperature/humidity inputs in Dew-Point Guard, ensure hot-side fan exhaust is unobstructed, and use a certified USB-PD power supply.

---

## Strict Telink OTA Lockout Policy

To prevent permanent hardware bricking or unauthorized firmware modification:

- **Macool strictly blocks all writes to Telink OTA / DFU GATT characteristics** (including OTA service/characteristic UUIDs ending in `...1912` / `...1910` and `PPlusOTA` advertising/endpoints).
- Macool will **never** support unofficial over-the-air firmware flashing. Firmware updates must only be performed with official manufacturer utilities.
- Any defect that weakens, bypasses, or disables the Telink OTA lockout guard is classified as a **critical vulnerability**.

---

## Permissions & App Sandbox Transparency

- **Bluetooth (`NSBluetoothAlwaysUsageDescription`):** Used solely to scan for and control supported BLE cooling hardware directly over local CoreBluetooth.
- **No App Sandbox:** Macool is distributed outside the Mac App Store without App Sandbox enabled strictly so it can open read-only IOKit connections to `AppleSMC` and `IOHIDEventSystemClient` for non-root MacBook temperature telemetry.
- **Zero Telemetry / Zero Network Calls:** Macool contains zero third-party Swift dependencies, makes no outbound network requests, and stores user preferences locally via `UserDefaults` (`io.github.ximmmi.macool`).
