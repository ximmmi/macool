# macOS Thermal Telemetry & Anti-Condensation Closed-Loop Control

This document describes the thermal sensing pipeline, Peltier (TEC) condensation physics, Magnus-Tetens dew-point guard, and dual-loop control architecture implemented in **MacoolCore**.

---

## 1. Non-Root Apple Silicon Thermal Sensing

Macool reads Apple Silicon temperatures **without `sudo` / root privileges** using a three-tier sensor fallback chain (`ThermalMonitor`):

| Tier | Backend API | Latency | Data Granularity on Apple M4 (`Mac16,12`) | Role |
| :---: | :--- | :---: | :--- | :--- |
| **1 (Primary)** | Direct `AppleSMC` (`IOKit`) | **~1.7 ms** (15 keys) | Direct die sensors: P-Core (`Tp*`), E-Core (`Te*`), GPU (`Tg*`), virtual hotspot (`TCMz`/`TVh*`), chassis (`Ts0P`/`Ts1P`), battery (`TB*`), system power (`PSTR`) | Primary closed-loop input |
| **2 (Fallback)** | `IOHIDEventSystemClient` | ~50 ms (46 services) | `PMU tdie*` / `PMU2 tdie*`, `gas gauge battery` (reads ~8–12 °C cooler than SMC die hotspots) | Cross-generation fallback if SMC unavailable |
| **3 (Emergency)** | `ProcessInfo.thermalState` | < 0.1 ms | Coarse 4-level OS thermal pressure (`.nominal` → `.critical`) | Safety fallback in VMs/sandboxes |

*(Note: `powermetrics` requires root and is intentionally not used. Because App Sandbox blocks `IOServiceOpen("AppleSMC")`, Macool is distributed un-sandboxed via GitHub Releases.)*

### Dynamic SMC Key Enumeration & Filtering
Apple reassigns SMC key suffixes between chip generations (M1 → M2 → M3 → M4). Instead of hardcoding a single generation's keys, Macool enumerates `#KEY` at startup, caches `KeyInfo` metadata by prefix (`Tp*`, `Te*`, `Tg*`, `Ts*`, `TB*`), decodes `flt ` / `ioft` / `sp78` types, and filters out unpopulated sentinel readings outside **`10.0 °C < T < 115.0 °C`** (e.g., `-21.8 °C` or constant `0.0 °C` keys).

### Swift 80-Byte C ABI Alignment Requirement for `AppleSMC`
The macOS kernel `SMCKeyData_t` struct has a strict **80-byte** C ABI size on both `arm64` and `x86_64`. Translating nested C structs naively in Swift causes Swift's compiler to pack trailing `UInt8` fields into nested tail padding (`MemoryLayout<SMCKeyData>.stride == 76`), triggering `kIOReturnBadArgument` (`0xe00002c2`) from `IOConnectCallStructMethod`. `AppleSMCSensor.swift` adds explicit padding bytes (`vers` +2 B, `keyInfo` +3 B, `data8` +1 B) and verifies `MemoryLayout<SMCKeyData>.stride == 80` in unit tests.

---

## 2. Peltier (TEC) Physics & Condensation Hazard on Fanless MacBooks

For a semiconductor thermoelectric cooler (TEC):

$$Q_c = \alpha I T_c - \frac{1}{2} I^2 R - K \Delta T, \qquad P_{\text{elec}} = I^2 R + \alpha I \Delta T, \qquad \mathrm{COP} = \frac{Q_c}{P_{\text{elec}}}$$

On a fanless **MacBook Air 13" M4 (`Mac16,12`)**:
1. **Severe Thermal Load Mismatch at Idle:** Idle MacBook Air system power (`PSTR`) is only ~**5 W** (bottom-case local flux ~2–4 W). Running a 36–37 W TEC unthrottled pulls an unloaded cold plate to `0 °C` in ~20 seconds and `-20 °C` within minutes — rapidly dropping the aluminum bottom case below room dew point and risking moisture ingress into unsealed chassis seams.
2. **Poor Full-Load Efficiency (COP Drop):** Joule heating ($I^2 R$) scales quadratically with current, dropping COP to `0.2–0.4` at 37 W (`~6,550 RPM`). Operating in the `4–23 W` range (Gears 0–3) delivers dramatically better COP and acoustic comfort.
3. **Thermal Lag (`15–45 s`):** Heat travels from the M4 silicon die through the logic board shield and aluminum chassis to the TEC cold plate with a 15–45 s RC lag, so raw instantaneous CPU spikes must be EMA-smoothed rather than chased cycle-by-cycle.
4. **Cooler Hardware Constraints (`PA1256`):** The RedMagic Cooler 8 Pro has **no Hall mount sensor**, **no ambient humidity sensor**, and **no fan-only mode on `0x1012`** (stopping via `0x1011 = 0x03` cuts both TEC and fan simultaneously). Anti-condensation protection must therefore stay active whenever cooling runs.

---

## 3. Magnus-Tetens Dew-Point Safety Model

Macool computes ambient dew point $T_{\text{dew}}$ using the **Magnus-Tetens approximation** ($a = 17.625,\ b = 243.04\ ^\circ\text{C}$):

$$\gamma(T, \text{RH}) = \ln\!\left(\frac{\text{RH}}{100}\right) + \frac{a \cdot T_{\text{ambient}}}{b + T_{\text{ambient}}}, \qquad T_{\text{dew}} = \frac{b \cdot \gamma}{a - \gamma}$$

In automatic dew-point mode, the cold-plate safety floor adds a configurable safety margin (default `+3.0 °C`, clamped to a configurable minimum floor, e.g., `20.0 °C` in standard auto preset or `-5 °C..35 °C` in simple manual-floor mode):

$$T_{\text{floor}} = \max\!\left(T_{\text{dew}} + \Delta T_{\text{margin}},\ T_{\min}\right)$$

### Reference Dew Point & Safe Floor Table ($T_{\text{floor}} = \max(T_{\text{dew}} + 3.0\ ^\circ\text{C},\ 20.0\ ^\circ\text{C})$)

| Ambient \ Humidity | 40% RH | 50% RH | 60% RH | 70% RH | 80% RH | 85% RH |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **20 °C** | 6.0 °C (20.0) | 9.3 °C (20.0) | 12.0 °C (20.0) | 14.4 °C (20.0) | 16.4 °C (20.0) | 17.4 °C (20.4) |
| **22 °C** | 7.8 °C (20.0) | 11.1 °C (20.0) | 13.9 °C (20.0) | 16.3 °C (20.0) | 18.4 °C (21.4) | 19.4 °C (22.4) |
| **24 °C** | 9.6 °C (20.0) | 12.9 °C (20.0) | 15.8 °C (20.0) | 18.2 °C (21.2) | 20.3 °C (23.3) | 21.3 °C (24.3) |
| **26 °C** | 11.4 °C (20.0) | 14.8 °C (20.0) | 17.6 °C (20.6) | 20.1 °C (23.1) | 22.3 °C (25.3) | 23.3 °C (26.3) |
| **28 °C** | 13.1 °C (20.0) | 16.6 °C (20.0) | 19.5 °C (22.5) | 22.0 °C (25.0) | 24.2 °C (27.2) | 25.2 °C (28.2) |
| **30 °C** | 14.9 °C (20.0) | 18.4 °C (21.4) | 21.4 °C (24.4) | 23.9 °C (26.9) | 26.2 °C (29.2) | 27.2 °C (30.2) |
| **32 °C** | 16.7 °C (20.0) | 20.3 °C (23.3) | 23.3 °C (26.3) | 25.8 °C (28.8) | 28.1 °C (31.1) | 29.2 °C (32.2) |

In addition to Macool's software guard, `0x101F` hardware overheat and subcooling protection (`07 00 FF FF`) stays enabled on the cooler itself as a firmware-level failsafe.

---

## 4. Dual-Loop Closed-Loop Control Architecture

### 4.1 Signal Conditioning (2-Second Control Tick)
- **Composite Mac Thermal Metric** (user-selectable: composite / CPU peak / GPU peak / max CPU-GPU):
  $$T_{\text{raw}} = 0.7 \cdot \max(T_{\text{P-core}}, T_{\text{GPU}}) + 0.3 \cdot \operatorname{mean}(T_{\text{E-core}})$$
- **Exponential Moving Average** ($\tau \approx 12\text{ s},\ \Delta t = 2\text{ s} \Rightarrow \alpha = 0.15$):
  $$T_{\text{ema}}[k] = 0.15 \cdot T_{\text{raw}}[k] + 0.85 \cdot T_{\text{ema}}[k-1]$$

### 4.2 Outer Loop: Thermal Curve State Machine
- Maps $T_{\text{ema}}$ across discrete stages from **Gear 0 (`0x28`, 4 W)** up to **Gear 8 (`0x50`, 32 W)** and optional **Diablo (`0x1017 = 0x01`, 37 W, gated on `fanLimit >= 8`)**.
- Enforces **asymmetric hysteresis** (typically `5–6 °C`), **step-up / step-down debounce**, and **minimum gear dwell time** (e.g., `25 s`) to eliminate audible fan hunting.
- Supports three built-in profiles (`Quiet`, `Balanced`, `Performance`) plus per-stage custom threshold editing (`35–100 °C`, monotonic with `≥ 2 °C` spacing).

### 4.3 Inner Loop: Anti-Condensation Guard & Idle Behavior
Evaluated on every 2 s tick against live cold-plate temperature $T_{\text{plate}}$ (`0x1015[0x04]`):

1. **Normal Zone ($T_{\text{plate}} > T_{\text{floor}} + 2.5\ ^\circ\text{C}$):** Outer-loop stage passes through unmodified.
2. **Caution Zone ($T_{\text{floor}} < T_{\text{plate}} \le T_{\text{floor}} + 2.5\ ^\circ\text{C}$):** Blocks further step-ups; steps down high gears to prevent overshoot.
3. **Trip / Lockout Zone ($T_{\text{plate}} \le T_{\text{floor}}$ or `0x1015[0x0A]` subcooling alert):** Overrides minimum dwell immediately and steps power down. Once at the lowest active tier, applies the user's selected **Idle / Anti-Condensation Behavior**:
   - **Keep-Alive 4 W (`.keepAlive4W`):** Holds deterministic Gear 0 (`0x28`, ~4 W / 3,390 RPM) for ultra-quiet continuous airflow without heat soak-back.
   - **Breeze Warm-Up (`.breezeWarmup`):** When $T_{\text{plate}} < 15\ ^\circ\text{C}$, engages firmware AI (`0x1018 = 0x01`) for 1–2 W pure fan-only warming, guarded by a `> 5 W` live-wattage tripwire that exits immediately if the onboard PID begins pulling power.
   - **Full Off (`.off`):** Cuts TEC and fan (`0x1011 = 0x03`) until $T_{\text{plate}} \ge T_{\text{floor}} + 3.0\ ^\circ\text{C}$ for 30 s.

### 4.4 Heat Soak-Back Mitigation & Sleep/Shutdown Hooks
- **Normal Idle Cooldown:** Because stopping the 8 Pro halts both TEC and fan (`0 RPM`), exiting high power (`> Gear 1` or Diablo) first ramps down to a low gear (`4–9 W`) for `25 s` to evacuate residual hot-side heatsink energy before cutting power.
- **Immediate Emergency Cutoff:** On `NSWorkspace.willSleepNotification`, `NSWorkspace.willPowerOffNotification`, `applicationWillTerminate`, or a condensation trip in `.off` mode, Macool skips soak-back and flushes `0x1011 = 0x03` immediately so the TEC never runs unattended while the Mac sleeps.

---

## 5. Power Supply Isolation

**Always power the RedMagic Cooler 8 Pro from an independent `≥ 45 W` USB-C PD 3.0 charger (`15 V / 3 A`), never from a MacBook USB-C port.**
- MacBook USB-C downstream ports source at most `15 W (5 V / 3 A)`, causing the cooler to cap `fanLimit < 8` (disabling top gears and 37 W Diablo mode) while generating extra PMIC waste heat inside the MacBook itself.
