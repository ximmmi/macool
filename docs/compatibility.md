# Compatibility & Hardware Requirements

---

## 1. Supported Active Coolers

| Cooler Model | Hardware ID / BLE Name | Control Status | Notes |
| :--- | :--- | :---: | :--- |
| **RedMagic Cooler 8 Pro** *(Cryo Cooler 8 Pro)* | `PA1256` / `RM Magcooler 8pro` | **Fully Supported** *(Verified on FW `V8.4.7` / HW `FV1B.3.6.8`)* | Full 9-gear (`0x28..0x50`, 4–32 W) + 37 W Diablo (`0x1017`), Firmware AI (`0x1018`), RGB (`0x1013`), `0x1015` live telemetry, `0x101F` protection alerts. |
| RedMagic Cooler 6 Pro+ | `REDMAGIC Cooler 6 pro+` | Cataloged *(Not yet enabled)* | Recognized during scan; safe-blocked until hardware-verified profile is added. |
| RedMagic VC Cooler 6 Pro | `PA1246` / `RM Magcooler 6pro` | Cataloged *(Not yet enabled)* | Uses different `0x1011`/`0x1012`/`0x1016` byte semantics from 8 Pro; PRs welcome. |
| RedMagic Magnetic Cooler 5 Pro | `RM Magcooler 5pro` | Cataloged *(Not yet enabled)* | Uses BGR LED order and 40% motor floor; PRs welcome. |
| RedMagic Cooler 4 Pro | `RM Magcooler 4pro` | Cataloged *(Not yet enabled)* | Legacy generation; PRs welcome. |

> **Why are earlier models blocked instead of falling back to 8 Pro bytes?**  
> RedMagic cooler generations share the vendor GATT service UUID (`d52082ad-...`) but have **incompatible byte meanings** (for instance, sending `0x00` to `0x1012` turns off a 6 Pro fan but overdrives an 8 Pro at ~32 W, and `0x1013` LED-off is `0x06` on 8 Pro vs `0x00` on 6 Pro). Macool strictly verifies model identity before sending control writes.

---

## 2. Supported Macs & macOS Versions

- **Operating System:** **macOS 14.0 (Sonoma)** or later.
  - On **macOS 26+ (Tahoe)** built with Xcode / macOS 26+ SDK, Macool renders native Apple **Liquid Glass** materials and controls.
  - On **macOS 14–25**, Macool gracefully falls back to `.ultraThinMaterial` and standard SwiftUI styling.
- **Mac Hardware:** Apple Silicon Macs (**M1, M2, M3, M4** MacBook Air & MacBook Pro).
  - Primary tested platform: **MacBook Air 13" M4 (`Mac16,12` / A3240)**.
  - `AppleSMCSensor` dynamically discovers SMC temperature keys at startup across chip generations and automatically falls back to `IOHIDEventSystemClient` (`PMU tdie*`) if needed.

---

## 3. USB-C Power Delivery Requirements

| Power Source | Result on RedMagic Cooler 8 Pro |
| :--- | :--- |
| **Dedicated `≥ 45 W` USB-C PD 3.0 Charger (`15 V / 3 A`)** *(Recommended)* | Unlocks all 9 gears (`fanLimit = 8`) plus **37 W Diablo** overclock mode (`0x1017 = 0x01`). |
| `20–30 W` USB-C PD Charger | Operates at capped `fanLimit < 8`; Macool automatically disables 37 W Diablo and displays the live gear cap. |
| **MacBook USB-C Port (`5 V / 3 A`, 15 W max)** *(Not Recommended)* | Severely underpowers the cooler, blocks top gears/Diablo, and increases MacBook internal PMIC heat and battery drain. |

---

## 4. BLE Single-Connection Coexistence (Phone App & Firmware OTA)

The RedMagic Cooler 8 Pro accepts **one BLE central connection at a time**:
- If your phone's official companion app is connected in the background, macOS will not see the cooler until the phone disconnects.
- When you want to check or perform an official firmware update on your phone, click **Yield to Phone** in Macool to temporarily disconnect without quitting the app. Macool never writes to the cooler's Telink OTA BLE service.

---

## 5. Community Ecosystem & Acknowledgments

Macool's clean-room protocol documentation and macOS engineering patterns benefited from open-source community research across the macOS and Android cooler ecosystems, including:
- [`hajarrashidi/redmagic-cooler-mac`](https://github.com/hajarrashidi/redmagic-cooler-mac) (MIT) and community PRs `#7`, `#8`, and `#9` (initial 6 Pro / 8 Pro / 5 Pro macOS explorations, `NSWorkspace` sleep cutoff, and TCC-preserving `codesign` requirements).
- [`Hitomatito/RedmagicCooler`](https://github.com/Hitomatito/RedmagicCooler) (MIT) for open-source Android BLE FIFO queue patterns.
- `exelban/stats`, `vladkens/macmon`, and `narugit/smctemp` for Apple Silicon non-root `AppleSMC` / `IOHID` sensor techniques.

---

## 6. Legal & Trademark Notice

**Macool** is an independent, unofficial open-source project. **Apple**, **Mac**, **MacBook**, **MacBook Air**, **MacBook Pro**, and **macOS** are registered trademarks of Apple Inc. **RedMagic**, **Nubia**, and **Cryo Cooler** are trademarks of Nubia Technology Co., Ltd. All product names are used solely to describe hardware compatibility.
