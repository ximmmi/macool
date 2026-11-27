import MacoolCore
import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject var appState: AppState
    @State private var showGear0ConfirmAlert = false

    private static let readbackDescriptors: [(uuid: String, name: String)] = [
        ("1011", "电源/霍尔开关"),
        ("1012", "手动制冷档位"),
        ("1013", "RGB 灯效"),
        ("1014", "冷板温度 (Int8-6)"),
        ("1017", "破坏神超频模式"),
        ("1018", "固件 AI 智能温控"),
        ("101C", "风扇转速回读"),
        ("101D", "实时功率回读"),
        ("101F", "过热/过冷硬件保护"),
        ("2A26", "硬件版本"),
        ("2A28", "固件版本"),
    ]

    private static let logTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topToolbarCard
                gattReadbacksSection
                HStack(alignment: .top, spacing: 14) {
                    protectionConfigSection
                    gear0BenchProbeSection
                }
                smcSummarySection
                bleEventLogSection
            }
            .padding(24)
        }
        .onAppear {
            appState.bleManager.syncEventLogSnapshot()
        }
        .alert("确认执行 Gear 0 (0x28) 安全试探？", isPresented: $showGear0ConfirmAlert) {
            Button("取消", role: .cancel) {}
            Button("开始 5 秒安全试探", role: .destructive) {
                appState.runGear0SafetyProbe()
            }
        } message: {
            Text(
                "不同固件批次对 0 档（0x1012 = 0x28）的响应可能存在差异（例如在 V8.4.7 / FV1B.3.6.8 上实测约 4W 极静运行，而 < 0x28 字节可能异常拉升至 ~32W）。\n\n本试探将写入 0x1012 = 0x28 最多持续 5 秒，期间每 0.5 秒监控实时功率（0x101A/0x1015），一旦超过 15W 将立即中断并回退至安全 1 档（0x2E）。请确认散热器已接独立电源且处于可观察状态。"
            )
        }
    }

    // MARK: - Top Toolbar Card

    private var topToolbarCard: some View {
        let telemetry = appState.bleManager.telemetry
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("硬件诊断台")
                        .font(.system(size: 22, weight: .bold))
                    HStack(spacing: 5) {
                        Circle()
                            .fill(appState.bleManager.connectionState.isConnected ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(appState.bleManager.connectionState.displayTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .liquidGlassCapsule(
                        tint: appState.bleManager.connectionState.isConnected
                            ? Color.green.opacity(0.18)
                            : nil
                    )
                }

                HStack(spacing: 12) {
                    Text("FW: \(appState.displayFirmwareVersion ?? "--")")
                    Text("HW: \(appState.displayHardwareVersion ?? "--")")
                    Text("PD fanLimit: \(telemetry.fanLimit)/8")
                        .foregroundStyle(telemetry.supportsDiabloByPD ? Color.secondary : Color.orange)
                    Text(telemetry.isFirmwareAIActive ? "固件 AI: 活跃 (0x80)" : "固件 AI: 关")
                        .foregroundStyle(telemetry.isFirmwareAIActive ? Color.cyan : Color.secondary)
                    if let rssi = appState.bleManager.rssi {
                        Text("RSSI: \(rssi) dBm")
                    }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
            }

            Spacer()

            LiquidGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        appState.bleManager.refreshAllCharacteristics()
                    } label: {
                        Label("刷新全部特征值", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .liquidGlassButton()
                    .disabled(!appState.bleManager.connectionState.isConnected)

                    Button {
                        appState.copyDiagnosticsToClipboard()
                    } label: {
                        Label(
                            appState.copiedDiagnosticsNotice ? "已复制报告" : "复制诊断报告",
                            systemImage: appState.copiedDiagnosticsNotice ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                    }
                    .liquidGlassButton(prominent: true, tint: .blue)
                }
            }
        }
    }

    // MARK: - GATT Readbacks Table

    private var gattReadbacksSection: some View {
        let readbacks = appState.bleManager.telemetry.lastRawReadbacks

        return VStack(alignment: .leading, spacing: 12) {
            Label("原始 GATT 特征值回读 (Service D52082AD / 180A)", systemImage: "cpu")
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ],
                spacing: 8
            ) {
                ForEach(Self.readbackDescriptors, id: \.uuid) { item in
                    let raw = readbacks[item.uuid]
                    HStack(spacing: 8) {
                        Text("0x\(item.uuid)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.blue)
                            .frame(width: 50, alignment: .leading)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                            Text(decodedSummary(for: item.uuid, raw: raw))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Text(raw.map { RedMagic8ProProtocol.hexString($0) } ?? "--")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .insetSurface(cornerRadius: 11)
                }
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func decodedSummary(for uuid: String, raw: Data?) -> String {
        guard let raw, !raw.isEmpty else { return "尚未回读" }
        let b0 = raw[raw.startIndex]
        switch uuid {
        case "1011":
            switch b0 {
            case 0x02: return "0x02 (ON；注意停机时亦可能回读 02)"
            case 0x03: return "0x03 (OFF)"
            case 0x01: return "0x01 (旧版霍尔)"
            default: return "未定义 (0x\(String(format: "%02X", b0)))"
            }
        case "1012":
            if let gear = CoolerGear.fromReadbackByte(b0) {
                return "\(gear.displayLabel) (raw=\(b0))"
            }
            return "低于 0x28 危险区 (raw=\(b0), 不回写)"
        case "1013":
            if let mode = CoolerRGBMode.decode(raw) {
                return "\(mode)"
            }
            return "未知灯效"
        case "1014":
            let temp = RedMagic8ProProtocol.decodeColdPlateTemp(b0)
            return "\(temp)°C (int8=\(Int(Int8(bitPattern: b0))), -6 校准)"
        case "1017":
            return b0 == 0x01 ? "开启 (37W 破坏神)" : "关闭"
        case "1018":
            return b0 == 0x01 ? "开启 (固件自主 AI)" : "关闭 (Mac 接管)"
        case "101C":
            if let rpm = RedMagic8ProProtocol.decodeFanRPM(raw) {
                return "\(rpm) RPM (uint16 BE)"
            }
            return "字节不足"
        case "101D":
            if let w = RedMagic8ProProtocol.decodeWatts(raw) {
                return "\(w) W"
            }
            return "超出 0..50W 范围"
        case "101F":
            if let cfg = ProtectionConfig.decode(raw) {
                return "主:\(cfg.masterSwitch ? "开" : "关") 过热:\(cfg.highTempWarningEnable ? "开" : "关") 过冷:\(cfg.lowTempWarningEnable ? "开" : "关")"
            }
            return "字节不足"
        case "2A26", "2A28":
            return String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters) ?? "非 UTF-8"
        default:
            return ""
        }
    }

    // MARK: - 0x101F Hardware Protection Card

    private var protectionConfigSection: some View {
        let cfg = appState.bleManager.telemetry.protectionConfig
        let raw = appState.bleManager.telemetry.lastRawReadbacks["101F"]

        return VStack(alignment: .leading, spacing: 10) {
            Label("0x101F 硬件保护状态", systemImage: "shield.lefthalf.filled")
                .font(.system(size: 14, weight: .semibold))

            HStack {
                Text("当前字节：")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(raw.map { RedMagic8ProProtocol.hexString($0) } ?? "-- -- -- --")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                Spacer()
            }

            if let cfg {
                VStack(alignment: .leading, spacing: 4) {
                    protRow("全局主开关 (bit 0)", enabled: cfg.masterSwitch)
                    protRow("过热保护 (bit 1)", enabled: cfg.highTempWarningEnable)
                    protRow("过冷/防结露保护 (bit 2)", enabled: cfg.lowTempWarningEnable)
                    HStack {
                        Text("阈值 (高 / 低)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(formatThreshold(cfg.highTempThreshold)) / \(formatThreshold(cfg.lowTempThreshold, signed: true))")
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                }
            } else {
                Text("连接并刷新后将显示 0x101F 固件保护位字段（出厂默认 07 00 FF FF）。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 8) {
                Button("恢复全开 (07 00 FF FF)") {
                    appState.bleManager.setProtectionConfig(.defaultEnabled)
                }
                .controlSize(.small)
                .liquidGlassButton(prominent: true, tint: .blue)
                .disabled(!appState.bleManager.connectionState.isConnected)

                Button("仅关过冷 (03 00 FF FF)") {
                    appState.bleManager.setProtectionConfig(.subcoolingDisabled)
                }
                .surfaceCapsuleButton(height: 28, horizontalPadding: 12)
                .disabled(!appState.bleManager.connectionState.isConnected)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 20)
    }

    private func protRow(_ title: String, enabled: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(enabled ? "开启" : "关闭")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(enabled ? Color.green : Color.orange)
        }
    }

    private func formatThreshold(_ byte: UInt8, signed: Bool = false) -> String {
        if byte == ProtectionConfig.defaultThresholdSentinel {
            return "默认(FF)"
        }
        if signed {
            return "\(Int(Int8(bitPattern: byte)))°C"
        }
        return "\(byte)°C"
    }

    // MARK: - Guarded Gear 0 (0x28) Bench Probe

    private var gear0BenchProbeSection: some View {
        let isProbing = appState.bleManager.isRunningGear0Probe
        let result = appState.bleManager.lastGear0ProbeResult
        let telemetry = appState.bleManager.telemetry

        return VStack(alignment: .leading, spacing: 10) {
            Label("实机安全试探：Gear 0 (0x28)", systemImage: "flame.circle")
                .font(.system(size: 14, weight: .semibold))

            Text("验证当前固件对 0 档 (`0x28`, 正常约 4W) 的行为：若实时功率 > 15W 将立即中断并回退至 `0x2E` (1 档 ~9W)。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if isProbing {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("正在安全试探 0x28 (5 秒监控中)…")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("实时: \(telemetry.watts.map { "\($0)W" } ?? "--") / \(telemetry.fanRPM.map { "\($0) RPM" } ?? "--")")
                            .font(.system(size: 11.5, design: .monospaced))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .insetSurface(cornerRadius: 12, tint: .orange)
            } else {
                Button {
                    showGear0ConfirmAlert = true
                } label: {
                    Label("安全试探 Gear 0 (0x28)", systemImage: "exclamationmark.shield")
                }
                .surfaceCapsuleButton(tint: .orange, height: 28, horizontalPadding: 12)
                .disabled(!appState.bleManager.connectionState.isConnected)
            }

            if let result {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(result.triggeredOverdriveProtection ? "检测到 <0x2E 暴走 Bug" : "Gear 0 运行正常")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(result.triggeredOverdriveProtection ? Color.red : Color.green)
                        Spacer()
                        Text("峰值 \(result.peakWatts)W / \(result.peakRPM) RPM")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Text(result.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .insetSurface(
                    cornerRadius: 12,
                    tint: result.triggeredOverdriveProtection ? .red : .green
                )
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 20)
    }

    // MARK: - SMC / IOHID Summary

    private var smcSummarySection: some View {
        let t = appState.latestThermal
        return VStack(alignment: .leading, spacing: 10) {
            Label("Mac 传感器摘要 (AppleSMC / IOHID)", systemImage: "thermometer.high")
                .font(.system(size: 14, weight: .semibold))

            if let t {
                HStack(spacing: 10) {
                    diagPill("数据源", t.source.rawValue)
                    diagPill("P-Core", String(format: "%.1f°C", t.cpuPeakC))
                    diagPill("E-Core", String(format: "%.1f°C", t.cpuECoreMeanC))
                    diagPill("GPU", String(format: "%.1f°C", t.gpuPeakC))
                    diagPill("活动 EMA", String(format: "%.1f°C", t.activeMetricEmaC))
                    diagPill("机身/电池", "\(t.chassisC.map { String(format: "%.1f°", $0) } ?? "-") / \(t.batteryC.map { String(format: "%.1f°", $0) } ?? "-")")
                    diagPill("PSTR", t.systemPowerW.map { String(format: "%.1fW", $0) } ?? "--")
                    diagPill("耗时", String(format: "%.1fms (%d)", t.pollDurationMs, t.sensorCount))
                }
            } else {
                Text("正在等待首次温度采样…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func diagPill(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Live Hex BLE Event Log

    private var bleEventLogSection: some View {
        let entries = appState.bleManager.eventLog
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("实时 BLE 十六进制通信日志", systemImage: "terminal")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("共 \(entries.count) 条")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button("清空日志") {
                    appState.bleManager.clearEventLog()
                }
                .surfaceCapsuleButton(height: 26, horizontalPadding: 12)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(Self.logTimeFormatter.string(from: entry.timestamp))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 78, alignment: .leading)

                                Text(entry.direction.rawValue)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(directionColor(entry.direction))
                                    .frame(width: 34, alignment: .leading)

                                if let char = entry.characteristic {
                                    Text(char)
                                        .foregroundStyle(.blue)
                                        .frame(width: 38, alignment: .leading)
                                }

                                if let hex = entry.hexPayload {
                                    Text(hex)
                                        .fontWeight(.medium)
                                        .padding(.horizontal, 4)
                                        .background(Color.primary.opacity(0.06))
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }

                                Text(entry.message)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)

                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 220)
                .insetSurface(cornerRadius: 12)
                .onChange(of: entries.last?.id) { _, lastID in
                    if let lastID {
                        proxy.scrollTo(lastID, anchor: .bottom)
                    }
                }
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func directionColor(_ direction: BLELogDirection) -> Color {
        switch direction {
        case .tx: return .indigo
        case .rx: return .teal
        case .notify: return .cyan
        case .info: return .secondary
        case .warn: return .orange
        case .error: return .red
        }
    }
}
