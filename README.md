<div align="center">

# Macool

**原生 macOS 半导体制冷（TEC）主动散热控制器**

[![简体中文](https://img.shields.io/badge/语言-简体中文-111827?style=flat-square)](README.md)
[![English](https://img.shields.io/badge/Lang-English-2563EB?style=flat-square)](README.en.md)

[![Swift CI](https://github.com/ximmmi/macool/actions/workflows/swift-ci.yml/badge.svg)](https://github.com/ximmmi/macool/actions/workflows/swift-ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-2563EB.svg)](LICENSE)

</div>

---

## 项目简介

**Macool** 是一款面向 Apple Silicon MacBook 的独立开源原生 macOS 主动散热控制器：

1. **原生 macOS 控温应用（`app/`）**：基于 SwiftUI、AppKit、CoreBluetooth 与免 root `AppleSMC` 构建，零第三方 SwiftPM 依赖，当前已完整适配 **红魔散热器 8 Pro**（`PA1256` / `RM Magcooler 8pro`，最高 37 W USB-PD 半导体制冷）。
2. **主动防结露安全保护**：内置 Magnus-Tetens 露点物理模型，在发挥半导体制冷性能的同时，防止机身底壳与内部元件跌破环境露点导致冷凝水风险。

---

## 核心特性

- **自动 8 档温控曲线** — 支持自定义 8 级散热曲线（从待机到 37 W 狂暴 Diablo 档），具备升降档迟滞（Hysteresis）、最小驻留时长（Dwell）、防抖滤波（Debounce）、负载后余热缓冲保持（Soak-Back）以及内置温控预设。
- **手动 9 档微调与 USB-PD 门控 37 W 狂暴模式** — 覆盖 `0–8` 共 9 个实测安全档位（协议字节 `0x28..0x50`，含实测 4 W 超低功耗 0 档），并根据实时 USB-PD 供电协商能力（`fanLimit >= 8`）自动门控 37 W Diablo 模式。
- **固件原生 AI PID 模式** — 一键启用散热器板载约 15–16 °C 恒温 PID 控制回路（`0x1018 = 0x01`）。
- **Magnus-Tetens 露点防结露保护（Dew-Point Guard）** — 支持环境预设、自定义室温 + 相对湿度，或直接滑动 `-5 °C` 至 `35 °C` 冷面下限；内置预警 / 触发 / 锁定三级状态机，以及 `<15 °C` 低功率（`1–2 W`）微风回温保护与 `>5 W` 异常功率熔断。
- **免 Root 读取 AppleSMC + IOHID 硬件温度** — 通过 80 字节 `AppleSMC` IOKit ABI 直读 Apple Silicon SoC 与机身传感器温度，自动平滑回退至 `IOHIDEventSystemClient` 与 `ProcessInfo.thermalState`，无需 `sudo` 或内核扩展。
- **原生 macOS 交互与程序化 3D 散热器舞台** — 纯图标 `MenuBarExtra` 菜单栏配合动态 Dock 图标切换（`.accessory` ↔ `.regular`）、可交互程序化 PBR SceneKit 3D 散热器模型（碳黑 / 冰霜白双配色）、原生 SwiftUI 矢量图标、运行时编译 Metal 光学透镜特效以及 Swift Charts 实时遥测曲线。
- **严格 Telink OTA 写入锁死** — 底层硬性屏蔽所有 Telink OTA / DFU 特征值（`...1912`/`...1910`、`PPlusOTA`）写入，杜绝误刷固件或变砖风险。
- **让位给手机（Yield-to-Phone）与休眠/退出紧急关机** — 支持一键释放蓝牙连接以随时切换回手机端控制；支持机身物理按键停机检测（`0x1015[0x05] = 0x7F`），并在系统休眠或应用退出时自动下发紧急关闭指令。

---

## 构建与运行

### 环境要求
- **macOS 14.0（Sonoma）** 或更高版本（推荐 Apple Silicon Mac）
- **Xcode 16+ / Swift 5.10+**（使用 Xcode 26+ 编译时将自动启用 macOS 26 Liquid Glass 材质效果）
- 已连接 USB-PD 电源适配器的受支持蓝牙散热器（开启 37 W 狂暴模式建议使用 ≥45 W USB-PD 充电头）

### 运行单元测试
```bash
cd app
swift test
```

### 构建并启动 `Macool.app`
```bash
cd app
./Scripts/build_app.sh
open build/Macool.app
```

也可通过环境变量自定义版本号与签名身份：

```bash
cd app
VERSION=1.0.0 BUILD_NUMBER=1 SIGNING_IDENTITY="-" ./Scripts/build_app.sh
```

### 权限说明与为何禁用 App Sandbox
- **蓝牙权限**：首次启动时 macOS 会请求蓝牙访问权限（`NSBluetoothAlwaysUsageDescription`），用于通过 CoreBluetooth 扫描并控制散热器。
- **刻意禁用 App Sandbox**：macOS App Sandbox 会拦截用户态进程打开 `AppleSMC` IOKit 客户端及部分 `IOHID` 温度传感器。禁用沙盒可让 Macool 在**无需 `sudo` / root 权限**的前提下直接读取精准的 Apple Silicon 芯片与机身温度。Macool 零第三方依赖，且不发起任何出站网络请求。

---

## 仓库目录结构

```text
macool/
├── app/                         # 原生 macOS SwiftPM 应用（MacoolCore、Macool、MacoolCoreTests）
├── docs/                        # 洁净室 BLE 协议规范、温控与防结露物理原理、兼容性列表与开发指南
├── tools/                       # 独立 Python/Bleak GATT 实测探针（ble_bench_probe.py）
├── .github/                     # Swift CI、版本发布打包与 Issue/PR 模板
├── README.md                    # 简体中文主文档（默认）
└── README.en.md                 # 英文文档（English）
```

---

## 技术文档与工具

- **[BLE 通信协议规范（`docs/protocol.md`）](docs/protocol.md)** — 洁净室整理的红魔散热器 8 Pro GATT 服务、指令字节、通知帧格式、USB-PD 功率门控与 Telink OTA 锁死边界。
- **[温控算法与防结露原理（`docs/thermal-control.md`）](docs/thermal-control.md)** — AppleSMC 80 字节 C ABI、IOHID 回退架构、Magnus-Tetens 露点公式、迟滞与余热缓冲设计。
- **[硬件兼容性列表（`docs/compatibility.md`）](docs/compatibility.md)** — 已验证散热器、后续路线图型号、测试过的 Mac 机型与 USB-PD 供电规格要求。
- **[开发者指南（`docs/development.md`）](docs/development.md)** — 源码构建细节、跨 Xcode / macOS 26 SDK 兼容方案及蓝牙探针使用方式。
- **[BLE 实测探针（`tools/ble_bench_probe.py`）](tools/ble_bench_probe.py)** — 基于 Python/Bleak 的命令行 GATT 扫描与受控功率测试脚本。

---

## 开源许可

本项目基于 **[MIT 许可证](LICENSE)** 开源。

---

## 安全警告与免责声明

> [!WARNING]
> **温控与结露安全警告**：半导体制冷（Peltier/TEC）散热器可将金属机身冷却至环境露点以下，从而在机身表面或内部产生冷凝水并造成不可逆的电子元件损坏。请务必在 **防结露保护（Dew-Point Guard）** 中填写准确的室温与相对湿度，避免在高湿环境下无人值守低温运行，确保热端风扇排风口无遮挡，并使用合规的 USB-PD 供电设备。使用本软件控制主动制冷硬件需自行承担相关风险。

> [!NOTE]
> **商标与非官方声明**：**Macool** 是一个独立、非官方的开源项目，**与努比亚技术有限公司（Nubia / 红魔 RedMagic）或 Apple Inc. 均无任何关联、合作或背书关系**。文中涉及的所有商标、产品名称及型号均归其各自所有者所有，仅用于说明硬件兼容性。
