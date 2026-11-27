# RedMagic Cooler 8 Pro — Clean-Room BLE GATT Protocol Specification

> **Status:** Hardware-verified on **RedMagic Cooler 8 Pro** (Model `PA1256`, advertised as `RM Magcooler 8pro`, Firmware `V8.4.7`, Hardware `FV1B.3.6.8`) using macOS CoreBluetooth and `bleak` bench characterization.  
> **Disclaimer:** This is an independent, clean-room interoperability specification documented for open-source macOS control. Macool is not affiliated with or endorsed by Nubia Technology Co., Ltd. or RedMagic.

---

## 1. Discovery & Advertising

| Parameter | Verified Value | Notes |
| :--- | :--- | :--- |
| **Advertising Service UUID** | `00004a41-0000-1000-8000-00805f9b34fb` (`0x4A41`) | Primary vendor control service `d52082ad-...` is omitted from unbonded advertisements. |
| **Local Name** | `RM Magcooler 8pro` | Match trimmed, case-insensitively. |
| **Manufacturer Specific Data** | Company ID `0x08CA` (`2250`, wire bytes `CA 08`), payload `[0x05, 0x08, ...]` | `0x05` = cooler family, `0x08` = 8 Pro. On macOS CoreBluetooth, `CBAdvertisementDataManufacturerDataKey` prepends the 2-byte little-endian Company ID (`data[0..1] == [0xCA, 0x08]`, `data[2] == 0x05`, `data[3] == 0x08`). Initial macOS scan packets may omit manufacturer data, so clients should accept either name match or `(0x08CA, 0x05, 0x08)`. |
| **OTA Bootloader Name (IGNORE)** | `PPlusOTA` | **Never connect to or write to** bootloader advertisements. |

### Passive Advertising Telemetry Snapshot (when Manufacturer Data is present)

Offsets below are relative to the start of the payload *after* the 2-byte Company ID (`CA 08`); add `+2` on macOS CoreBluetooth:

| Payload Offset | Size | Field | Interpretation |
| :---: | :---: | :--- | :--- |
| `0` | 1 B | `deviceFamily` | `0x05` (cooler) |
| `1` | 1 B | `deviceModel` | `0x08` (8 Pro) |
| `2` | 1 B | `powerState` | `0x02` = ON, `0x03` = OFF |
| `3` | 1 B | `gearByte` | Current manual gear byte (`0x28..0x50`) |
| `4..7` | 4 B | `rgbState` | `[mode, R, G, B]` |
| `8` *(if len > 8)* | 1 B | `rawTemp` | Signed `Int8` cold-plate raw temperature (`Int8 - 6` °C) |

---

## 2. Transport Layer & Firmware Quirks

- **No Bonding / No Auth / No Keepalive:** Plain unbonded BLE GATT. There is no pairing handshake, encryption challenge, periodic keepalive ping, or flash-commit magic packet (`aa631102dd` is unused).
- **Single BLE Central Slot:** The cooler accepts only **one** active BLE central connection. While a phone app is connected, macOS cannot discover or connect to the cooler.
- **Strict Serialized Write-With-Response Queue:** The MCU silently drops overlapping or back-to-back GATT writes. Serialize every write using `CBCharacteristicWriteType.withResponse` (`response=True`), waiting for completion plus `15–20 ms` pacing — and allow **`~200 ms`** between power switches (`0x1011`) and gear/boost writes (`0x1012` / `0x1017`).
- **Idle Readback Trap (`readBackReflectsState = false`):** Upon initial connection while stopped, `0x1011` may read back `0x02` and `0x1012` may read back `0x00`. **Never** mirror initial readback back to the cooler (writing `0x00` to `0x1012` triggers a ~32 W overdrive!). Treat `0x1015` subtype `0x05` (`0x7F` = stopped, `0x00` = running, `0x80` = onboard AI active) as the authoritative runtime state.
- **Power-On Auto-Start:** Plugging USB-C power into the 8 Pro immediately starts cooling before any BLE central connects.
- **Physical Button Precedence:** Pressing the cooler's physical button stops TEC, fan, and RGB while keeping BLE connected (`0x1015` emits `05 7F 00 00`). Hosts should detect this transition and avoid blindly overwriting `0x1011 = 0x02` until the user resumes control.

---

## 3. GATT Service & Characteristic Map

All 16-bit short UUIDs expand with the standard Bluetooth Base UUID `0000XXXX-0000-1000-8000-00805f9b34fb`.

### 3.1 Primary Vendor Control Service: `d52082ad-e805-9f97-9d4e-1c682d9c9ce6`

| Char UUID | Live Properties (`V8.4.7`) | Payload | Subscribe? | Role |
| :---: | :--- | :---: | :---: | :--- |
| **`0x1011`** | Read / Write | 1 B | No | **Power Switch** (`0x02` = ON, `0x03` = OFF) |
| **`0x1012`** | Read / Write | 1 B | No | **Manual Cooling Gear** (`0x28..0x50`, 9 discrete gears; **never write `< 0x28`**) |
| **`0x1013`** | Read / Write | 4 B | No | **RGB Lighting** (`[mode, R, G, B]`; `0x06` = OFF) |
| **`0x1014`** | Read | 1 B | No | **Cold-Plate Temperature** (`Int8(raw) - 6` °C) |
| **`0x1015`** | Read / Notify (`0x2902`) | 2–5 B | **Yes** | **Primary Multiplexed Telemetry & Alerts** (sole active Notify stream on `V8.4.7`) |
| `0x1016` | Read / Notify | 16 B | No | Legacy telemetry slot — reads 16 zero bytes and stays silent on 8 Pro |
| **`0x1017`** | Read / Write | 1 B | No | **Overclock / Diablo Mode** (`0x00` = OFF, `0x01` = ON, ~37 W / ~6,550 RPM) |
| **`0x1018`** | Read / Write | 1 B | No | **Onboard Firmware AI Auto-Temp** (`0x00` = OFF, `0x01` = ON, ~15–16 °C NTC PID) |
| `0x1019` / `0x101A` | *(Absent on `V8.4.7`)* | — | Optional | Dedicated RPM / Watts notify channels present in some host stacks; **absent on `V8.4.7`** (`0x1015` delivers all live updates) |
| **`0x101C`** | Read *(do not write)* | 2 B | No | **Fan RPM Readback** (`uint16` Big-Endian) |
| **`0x101D`** | Read *(do not write)* | 1 B | No | **Live Power Readback** (`uint8`, `0..50` W) |
| **`0x101F`** | Read / Write | 4 B | No | **Hardware Overheat / Subcooling Protection & Alert ACK** (`[flags, eventId, hi, lo]`) |

### 3.2 Device Information Service: `0000180a-0000-1000-8000-00805f9b34fb`

| Char UUID | Format | Example (`8 Pro`) | Meaning |
| :---: | :--- | :--- | :--- |
| **`0x2A26`** | UTF-8 | `FV1B.3.6.8` | Hardware / bootloader revision |
| **`0x2A28`** | UTF-8 | `V8.4.7` | Firmware / software revision |

### 3.3 OTA Services (STRICT LOCKOUT — DO NOT TOUCH)

| Service UUID | Characteristic UUID | Safety Rule |
| :--- | :--- | :--- |
| `00010203-0405-0607-0809-0a0b0c0d1912` | `00010203-0405-0607-0809-0a0b0c0d2b12` | **Telink BLE OTA service.** Never discover, write, or interact with this service during normal control. |
| `00010203-0405-0607-0809-0a0b0c0d1910` | `00010203-0405-0607-0809-0a0b0c0d1913` | **Legacy Telink OTA service.** Ignore completely. |

---

## 4. Detailed Characteristic Reference

### 4.1 `0x1011` — Power Switch (1 Byte)

- `0x02`: Cooling **ON** (resumes TEC + fan).
- `0x03`: Cooling **OFF** (stops both TEC and fan; ~1 W BLE idle, `0 RPM`; `0x1015` emits `05 7F 00 00`).

### 4.2 `0x1012` — Manual Cooling Gear (1 Byte, Discrete Plateaus)

On firmware `V8.4.7`, `0x1012` echoes back any byte written, but the power stage quantizes inputs into discrete wattage plateaus (intermediate bytes such as `0x30`, `0x32`, `0x34` all settle at `16 W`; values `> 0x50` clamp cleanly to Gear 8 at `31–32 W`).

> **CRITICAL SAFETY HAZARD (`< 0x28` Overdrive):**  
> Never write values below `0x28` (especially `0x00..0x20`) to `0x1012`. Firmware treats sub-minimum values as an overdrive (~32 W full power). Always stop cooling with **`0x1011 = 0x03`**, never `0x1012 = 0x00`.

| Gear | Canonical Byte | Decimal | Measured Power (`V8.4.7`) | Measured Fan RPM | Notes |
| :---: | :---: | :---: | :---: | :---: | :--- |
| **Gear 0** | **`0x28`** | `40` | **4 W** | ~3,390 RPM | Verified safe ultra-low gear on `V8.4.7` (ideal for quiet idle & gentle soak-back) |
| **Gear 1** | **`0x2E`** | `46` | **8–9 W** | ~3,420–3,810 RPM | Minimum safe floor on unverified firmware |
| **Gear 2** | **`0x34`** | `52` | **16 W** | ~3,990–4,050 RPM | |
| **Gear 3** | **`0x3A`** | `58` | **23 W** | ~4,140–4,200 RPM | |
| **Gear 4** | **`0x40`** | `64` | **26–27 W** | ~4,470–4,550 RPM | |
| **Gear 5** | **`0x44`** | `68` | **26–27 W** | ~4,700–4,950 RPM | Higher fan airflow plateau |
| **Gear 6** | **`0x48`** | `72` | **29 W** | ~4,980 RPM | |
| **Gear 7** | **`0x4C`** | `76` | **31 W** | ~5,180 RPM | |
| **Gear 8** | **`0x50`** | `80` | **31–32 W** | ~5,100–5,460 RPM | Max manual gear |
| **Diablo** | `0x50` + `0x1017=01` | — | **~37 W** | **~6,550–6,580 RPM** | Reaches 37 W within ~3 s; requires `fanLimit >= 8` (≥ 45 W USB-PD) |

**Preconditions for Manual Writes:**
1. Disable onboard AI (`0x1018 = 0x00`) and Diablo (`0x1017 = 0x00`) before writing manual gears.
2. Cap target gear index to `fanLimit` reported by `0x1015[0x07]` (`0..8`).

### 4.3 `0x1013` — RGB Lighting (4 Bytes: `[mode, R, G, B]`)

| Payload (Hex) | Effect |
| :--- | :--- |
| `01 00 00 00` | Rainbow |
| `02 00 00 00` | Multi-color breathing |
| `03 RR GG BB` | Monochrome breathing |
| `04 RR GG BB` | Solid static color |
| **`06 00 00 00`** | **LED OFF** *(note: `0x00` is NOT off on 8 Pro!)* |

### 4.4 `0x1014` & `0x1015[0x04]` — Cold-Plate Temperature (1 Signed Byte)

$$\text{temp}_{\text{plate}}\ (^\circ\text{C}) = \text{Int8}(\text{rawByte}) - 6$$

- Uses two's-complement signed 8-bit decoding (e.g., `0xF5` = `-11` → `-17 °C`; `0x18` = `+24` → `+18 °C`).
- Only **one** temperature channel (cold-plate NTC) is exposed over BLE; hot-side heatsink temperature, ambient temperature, and Hall mount sensing are absent on the 8 Pro.

### 4.5 `0x1015` — Multiplexed Status & Telemetry Stream (Notify, 2–5 Bytes)

Packet structure: `[subType, d0, d1, d2, ...]`:

| `subType` | Payload | Decoding |
| :---: | :--- | :--- |
| **`0x01`** | `[power]` | Power state echo (`0x02` ON / `0x03` OFF) |
| **`0x02`** | `[gear]` | Manual gear echo (`0x28..0x50`) |
| **`0x03`** | `[mode, R, G, B]` | RGB lighting echo |
| **`0x04`** | `[rawTemp]` | Cold-plate temperature: `Int8(rawTemp) - 6` °C |
| **`0x05`** | `[runState]` | `0x7F` = **Stopped / OFF**; `0x00` / `0x01` = Manual running; `0x80` / `0x81` = **Onboard AI Auto-Temp active** |
| **`0x07`** | `[fanLimit]` | USB-PD negotiated max gear (`0..8`). If `< 8`, adapter is `< 45 W` and Diablo (`0x1017=01`) is unavailable |
| **`0x08`** | `[rpmHi, rpmLo]` | Fan speed: `(UInt16(rpmHi) << 8) \| UInt16(rpmLo)` (**Big-Endian**) |
| **`0x09`** | `[watts]` | Live input power: `UInt8(watts)` (valid range `0..50` W) |
| **`0x0A`** | `[warnType, eventId, temp]` | Hardware thermal alert: `warnType == 0x01` Overheat, `0x02` Subcooling (triggers 2-min firmware auto-shutdown); echo `eventId` to `0x101F` to ACK |

### 4.6 `0x1017` — Overclock / Diablo Mode (1 Byte)

- `0x00`: OFF
- `0x01`: ON (~37 W / ~6,550 RPM). Requires `fanLimit >= 8` and `0x1018 = 0x00`.

### 4.7 `0x1018` — Onboard Firmware AI Auto-Temp (1 Byte)

- `0x00`: OFF (**required** for Mac host-driven closed-loop control).
- `0x01`: ON (flips `0x1015[0x05]` to `0x80`).

**Verified Live Physics on `V8.4.7`:** `0x1018 = 0x01` runs an **autonomous onboard cold-plate NTC PID targeting ~15–16 °C** (it receives zero host CPU/GPU temperature data):
- When cold plate `< ~15 °C`: firmware cuts TEC power to **`1–2 W`** while spinning the fan at **`~3,360 RPM`** (pure fan-only rewarming).
- When cold plate `>= ~18–23 °C`: firmware **ramps TEC UP to `23–27 W`** to pull the cold plate back down to `15–16 °C`, then smoothly modulates power (`22 W → 14 W → 10 W → 5 W`).
- **Control implication:** Never enable `0x1018 = 0x01` blindly as a "low-power idle" on a warm MacBook! Use Gear 0 (`0x1012 = 0x28`, deterministic `4 W`) when warm, and gate `0x1018 = 0x01` breeze warm-up strictly below `15 °C` with a `> 5 W` live-wattage safety tripwire.

### 4.8 `0x101F` — Hardware Thermal Protection & Alert ACK (4 Bytes)

Format: `[flags, eventId, highTempThresh, lowTempThresh]`

- **`flags` bitmask:** Bit 0 (`0x01`) master enable, Bit 1 (`0x02`) overheat protection, Bit 2 (`0x04`) subcooling protection, Bit 3 (`0x08`) alert ACK flag.
- **Thresholds:** `0xFF, 0xFF` = firmware built-in defaults (recommended).

| Action | Hex Payload | Notes |
| :--- | :---: | :--- |
| Enable Overheat + Subcooling (Factory Default) | `07 00 FF FF` | Recommended hardware failsafe floor |
| Disable Subcooling Only (Keep Overheat) | `03 00 FF FF` | Disables firmware 2-min low-temp cutoff |
| Acknowledge `0x1015[0x0A]` Alert | `0F <eventId> FF FF` | Preserves `flags & 0x07` and sets `ack (0x08)` |

---

## 5. Quick-Reference Wire Cheat Sheet

All writes target `d52082ad-e805-9f97-9d4e-1c682d9c9ce6` with **Write With Response**:

| Action | Char | Bytes (Hex) | Precondition |
| :--- | :---: | :---: | :--- |
| Cooling ON | `0x1011` | `02` | — |
| Cooling OFF | `0x1011` | `03` | Always use this to stop (never `0x1012 = 00`) |
| Set Manual Gear 0..8 | `0x1012` | `28, 2E, 34, 3A, 40, 44, 48, 4C, 50` | Assert `0x1018 = 00`, `0x1017 = 00`, cap to `fanLimit` |
| Enable 37 W Diablo | `0x1017` | `01` | Assert `0x1018 = 00`; requires `fanLimit >= 8` |
| Disable Diablo | `0x1017` | `00` | — |
| Enable / Disable Firmware AI | `0x1018` | `01` / `00` | Autonomous ~15–16 °C cold-plate PID |
| RGB Off / Solid / Rainbow | `0x1013` | `06 00 00 00` / `04 RR GG BB` / `01 00 00 00` | `0x06` is OFF |
| Keep Hardware Protection ON | `0x101F` | `07 00 FF FF` | Recommended failsafe |
