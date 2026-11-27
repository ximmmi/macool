import AppKit
import Charts
import MacoolCore
import SwiftUI

struct DeviceOverviewView: View {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var isRegulatingDew: Bool {
        guard appState.antiCondensationEnabled,
              let zone = appState.latestOutput?.dewPointEvaluation.zone
        else { return false }
        return zone == .trip || zone == .cooldownLockout
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topHeaderBar
                blockingFaultBannerOnly
                mainSplitStage
                liveTrendCard
            }
            .padding(22)
        }
        .onChange(of: appState.heroVisualMode) { oldMode, newMode in
            if oldMode == .interactive3D && newMode == .compact2D {
                Cooler3DTextureCache.purge()
            }
        }
    }

    // MARK: - Top Header (Fixed-Slot Horizontal Status Pills, Zero-CLS, Zero Duplicated Buttons)

    private var topHeaderBar: some View {
        let eval = appState.latestOutput?.dewPointEvaluation

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(appState.activeDeviceTitle)
                        .font(.system(size: 22, weight: .bold))

                    LiquidGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            // Connection Status Pill (soft tinted Liquid Glass, no screaming solid neon)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(connectionStatusColor)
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

                            // Fixed-slot inline Anti-Condensation steady-state indicator (0.0 pt vertical shift!)
                            if isRegulatingDew, let eval {
                                Button {
                                    appState.selectedTab = .safety
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: appState.latestOutput?.stage == .breezeWarmup ? "wind" : "drop.degreesign.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.cyan)
                                        Text(
                                            appState.latestOutput?.stage == .breezeWarmup
                                                ? "柔风回温防潮"
                                                : (eval.zone == .trip ? "防结露控温中" : "冷板回温防潮")
                                        )
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .liquidGlassCapsule(tint: Color.cyan.opacity(0.20), interactive: true)
                                }
                                .buttonStyle(.plain)
                                .help("冷板已达安全底线 \(Int(eval.effectiveFloorC.rounded()))°C，系统正在自动稳控功率防止凝水（点击调整底线）")
                                .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            }
                        }
                    }
                    .animation(.easeInOut(duration: 0.22), value: isRegulatingDew)
                }

                HStack(spacing: 8) {
                    // Distinct device/power summary (never duplicates the Power Switch subtitle!)
                    Text(headerDeviceSummary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)

                    deviceVersionBadge
                }
            }

            Spacer(minLength: 8)

            // Only show primary connection CTA when disconnected/yielded (sidebar already holds "让出给手机"!)
            if appState.bleManager.isYieldedToPhone {
                Button {
                    appState.bleManager.resumeFromYield()
                } label: {
                    Label("恢复 Mac 控制", systemImage: "laptopcomputer")
                }
                .liquidGlassButton(prominent: true, tint: .blue)
            } else if !appState.bleManager.connectionState.isConnected {
                Button {
                    appState.bleManager.reconnectNow()
                } label: {
                    Label("连接散热器", systemImage: "dot.radiowaves.left.and.right")
                }
                .liquidGlassButton(prominent: true, tint: .blue)
            }
        }
    }

    private var deviceVersionBadgeText: String {
        let fw = appState.displayFirmwareVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hw = appState.displayHardwareVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validFW = (fw?.isEmpty == false) ? fw : nil
        let validHW = (hw?.isEmpty == false) ? hw : nil

        switch (validFW, validHW) {
        case let (f?, h?):
            return "固件 \(f) · 硬件 \(h)"
        case let (f?, nil):
            return "固件 \(f)"
        case let (nil, h?):
            return "硬件 \(h)"
        case (nil, nil):
            return "固件 --"
        }
    }

    private var deviceVersionTooltip: String {
        let fw = appState.displayFirmwareVersion ?? "未读取"
        let hw = appState.displayHardwareVersion ?? "未读取"
        return "固件版本 (0x2A28)：\(fw)\n硬件版本 (0x2A26)：\(hw)"
    }

    private var deviceVersionBadge: some View {
        let hasVersion = (appState.displayFirmwareVersion != nil) || (appState.displayHardwareVersion != nil)
        return HStack(spacing: 4) {
            Image(systemName: "cpu")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(deviceVersionBadgeText)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(hasVersion ? Color.secondary : Color.secondary.opacity(0.65))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .liquidGlassCapsule()
        .fixedSize(horizontal: true, vertical: false)
        .help(deviceVersionTooltip)
    }

    private var headerDeviceSummary: String {
        let telemetry = appState.bleManager.telemetry
        if appState.bleManager.connectionState.isConnected {
            if telemetry.supportsDiabloByPD {
                return "独立供电充足 · 最高支持 37W 全速制冷"
            } else {
                return "供电功率受限 · 当前最高支持 \(telemetry.fanLimit) 档（建议 ≥45W 独立充电头）"
            }
        }
        if appState.bleManager.isYieldedToPhone {
            return "已暂时让出蓝牙连接，手机可随时接管使用"
        }
        return "靠近 Mac 并接通独立电源即可自动连接"
    }

    private var connectionStatusColor: Color {
        switch appState.bleManager.connectionState {
        case .ready: return .green
        case .scanning, .connecting, .discovering: return .blue
        case .yieldedToPhone: return .orange
        case .bluetoothUnavailable: return .red
        case .disconnected, .sleeping: return .secondary
        }
    }

    // MARK: - Blocking Fault Banners ONLY (Never for frequent Anti-Condensation / Soak-Back / PD!)

    @ViewBuilder
    private var blockingFaultBannerOnly: some View {
        if appState.isUserPaused {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("机身按键已暂停")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("检测到散热器被手动关闭，已停止自动唤醒。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("恢复制冷") {
                    appState.resumeFromUserPause()
                }
                .liquidGlassButton(prominent: true, tint: .orange)
            }
            .padding(14)
            .surfaceCard(cornerRadius: 16, tint: .orange)
        } else if let alert = appState.bleManager.telemetry.activeAlert, alert.type == .overheat {
            HStack(spacing: 12) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("散热器温度过高保护")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("请检查散热器风扇与进出风道是否被遮挡。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .surfaceCard(cornerRadius: 16, tint: .red)
        }
    }

    // MARK: - Main 2-Column Split Stage

    private var mainSplitStage: some View {
        HStack(alignment: .top, spacing: 18) {
            heroVisualColumn
                .frame(width: 300)

            controlConsoleColumn
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Left Column: Hero Product Stage + Fixed-Height 2x2 Stats (Zero-CLS)

    private var heroVisualColumn: some View {
        let telemetry = appState.bleManager.telemetry
        let thermal = appState.latestThermal
        let model = appState.activeDeviceModel

        return VStack(spacing: 12) {
            CoolerHeroStageView(
                model: model,
                colorway: appState.activeColorway,
                visualMode: appState.heroVisualMode,
                supportsInteractive3D: model.supportsInteractive3D,
                rgbModeKind: appState.rgbModeKind,
                rgbColor: appState.rgbColor,
                rpm: telemetry.fanRPM ?? 0,
                isCooling: appState.isActivelyCooling,
                isDiablo: appState.isDiabloActive,
                lowPower3D: appState.lowPower3DVisuals
            )
            .padding(.top, 2)

            if model.supportsColorwaySelection || model.supportsInteractive3D {
                HeroVisualControlStrip(
                    supportsColorway: model.supportsColorwaySelection,
                    supportsInteractive3D: model.supportsInteractive3D,
                    selectedColorway: appState.activeColorway,
                    onSelectColorway: { appState.setActiveColorway($0) },
                    visualMode: $appState.heroVisualMode
                )
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ],
                spacing: 10
            ) {
                statCell(
                    icon: "bolt.fill",
                    tint: appState.isDiabloActive ? .red : .blue,
                    label: "实时功率",
                    trailingTag: nil,
                    value: telemetry.watts.map { "\($0) W" } ?? "-- W",
                    subtitle: powerCellSubtitle,
                    subtitleColor: (!telemetry.supportsDiabloByPD && appState.bleManager.connectionState.isConnected) ? .orange : .secondary,
                    highlightTint: appState.isDiabloActive ? .red : nil
                )

                statCell(
                    icon: "snowflake",
                    tint: .cyan,
                    label: "冷板温度",
                    trailingTag: isRegulatingDew ? "恒温" : nil,
                    value: telemetry.coldPlateC.map { "\($0)°C" } ?? "--°C",
                    subtitle: coldPlateSubtitle,
                    subtitleColor: isRegulatingDew ? .cyan : .secondary,
                    highlightTint: isRegulatingDew ? .cyan : nil
                )

                statCell(
                    icon: "fan.fill",
                    tint: .teal,
                    label: "风扇转速",
                    trailingTag: nil,
                    value: telemetry.fanRPM.map { "\($0)" } ?? "--",
                    subtitle: "RPM",
                    subtitleColor: .secondary,
                    highlightTint: nil
                )

                statCell(
                    icon: "laptopcomputer",
                    tint: .indigo,
                    label: "Mac 温度",
                    trailingTag: nil,
                    value: thermal.map { "\(Int($0.activeMetricEmaC.rounded()))°C" } ?? "--°C",
                    subtitle: thermal.map {
                        "CPU \(Int($0.cpuPeakC.rounded()))° · GPU \(Int($0.gpuPeakC.rounded()))°"
                    } ?? "正在监测",
                    subtitleColor: .secondary,
                    highlightTint: nil
                )
            }
        }
        .padding(16)
        .surfaceCard(cornerRadius: 20)
    }

    private var powerCellSubtitle: String {
        let t = appState.bleManager.telemetry
        if appState.isDiabloActive { return "37W 超频" }
        if appState.bleManager.connectionState.isConnected && !t.supportsDiabloByPD {
            return "当前最高 \(t.fanLimit) 档"
        }
        return "最高 37W"
    }

    private var coldPlateSubtitle: String {
        guard appState.bleManager.telemetry.coldPlateC != nil else {
            return "未连接"
        }
        guard appState.antiCondensationEnabled else {
            return "防结露已关闭"
        }
        let eval = appState.latestOutput?.dewPointEvaluation
        let floor = Int((eval?.effectiveFloorC ?? appState.effectiveFloorSummary.floorC).rounded())
        switch eval?.zone {
        case .trip: return "守住底线 \(floor)°C 防凝水"
        case .cooldownLockout: return "回温防潮 · 底线 \(floor)°C"
        case .caution: return "接近底线 \(floor)°C"
        case .normal, nil: return "底线 \(floor)°C · 安全"
        }
    }

    private func statCell(
        icon: String,
        tint: Color,
        label: String,
        trailingTag: String?,
        value: String,
        subtitle: String,
        subtitleColor: Color,
        highlightTint: Color?
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                if let trailingTag {
                    Text(trailingTag)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(height: 16)

            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 28, alignment: .leading)

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(subtitleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.84)
                .frame(height: 15, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 88, alignment: .topLeading)
        .insetSurface(cornerRadius: 14, tint: highlightTint)
        .animation(.easeInOut(duration: 0.22), value: highlightTint != nil)
    }

    // MARK: - Right Column: Crystal-Clear Control Console

    private var controlConsoleColumn: some View {
        VStack(spacing: 14) {
            masterPowerSwitchCard
            controlModeAndGearCard
            quickTogglesCard
        }
    }

    /// 1. Unmistakable Master Cooling Power Switch (iOS 26 Elongated Pill Liquid Glass Switch!)
    private var masterPowerSwitchCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill((appState.isPowerEnabled ? (appState.isDiabloActive ? Color.red : Color.cyan) : Color.secondary).opacity(0.16))
                    .frame(width: 42, height: 42)
                Image(systemName: "power")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(appState.isPowerEnabled ? (appState.isDiabloActive ? Color.red : Color.cyan) : Color.secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("制冷开关")
                    .font(.system(size: 16, weight: .bold))
                Text(appState.powerStatusSubtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $appState.isPowerEnabled)
                .controlSize(.large)
                .liquidGlassSwitch(
                    tint: appState.isDiabloActive ? .red : .blue,
                    hidesLabel: true
                )
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .surfaceCard(
            cornerRadius: 20,
            tint: appState.isPowerEnabled
                ? (appState.isDiabloActive ? .red : .cyan)
                : nil
        )
    }

    /// 2. Clear 3-Way Control Style (智能联动 | 手动控档 | 固件 AI) + Zero-Shrink Cards / 9-Gear Strip
    private var controlModeAndGearCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("控制方式")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                LiquidGlassSegmentedControl(
                    items: ActiveControlStyle.allCases.map {
                        .init($0, title: $0.displayName)
                    },
                    selection: $appState.activeControlStyle,
                    tint: .cyan,
                    height: 32
                )
                .frame(width: 274)
            }

            switch appState.activeControlStyle {
            case .auto:
                autoStylePanel
            case .manual:
                manualGearPanel
            case .firmwareAI:
                firmwareAIPanel
            }
        }
        .opacity(appState.isPowerEnabled ? 1.0 : 0.55)
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private var autoStylePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择自动温控风格，系统将根据电脑温度平稳调节制冷档位。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            SelectableOptionCardRow(
                items: [CurvePreset.quiet, .balanced, .performance].map { preset in
                    .init(
                        preset,
                        title: AppState.friendlyPresetName(preset),
                        subtitle: AppState.friendlyPresetSubtitle(preset)
                    )
                },
                selection: appState.curveConfig.preset == .custom ? nil : appState.curveConfig.preset,
                accent: .cyan,
                spacing: 10,
                minHeight: 76
            ) { preset in
                appState.applyCurvePreset(preset)
            }

            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundStyle(.cyan)
                    if appState.curveConfig.preset == .custom {
                        Text("正在使用自定义曲线 · 当前 \(appState.friendlyStageName(appState.latestOutput?.stage ?? .off))")
                    } else {
                        Text("当前自动匹配：\(appState.friendlyStageName(appState.latestOutput?.stage ?? .off))")
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    appState.selectedTab = .curve
                } label: {
                    HStack(spacing: 3) {
                        Text("自定义曲线")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
            }
        }
    }

    private var manualGearPanel: some View {
        let fanLimit = appState.bleManager.telemetry.fanLimit
        let supportsDiablo = appState.bleManager.telemetry.supportsDiabloByPD

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选择固定档位")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if appState.manualDiablo && supportsDiablo {
                    Text("已开启破坏神 37W 超频")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.red)
                } else {
                    let g = CoolerGear.clamped(gearNumber: appState.manualGear)
                    Text(g == .gear0 ? "0 档 · 约 4W (极静微冷)" : "\(g.rawValue) 档 · 约 \(g.nominalWatts)W")
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                }
            }

            // Unified 0–8 hardware-verified 9-gear track (concentric 14/10pt, sliding Liquid Glass lens)
            TactileGearStrip(
                selectedGear: appState.manualGear,
                fanLimit: fanLimit,
                isDiabloActive: appState.manualDiablo && supportsDiablo
            ) { gear in
                appState.setManualGearDirectly(gear)
            }

            // Dedicated 37W Diablo Overclock Switch Row
            HStack(spacing: 12) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(appState.manualDiablo && supportsDiablo ? Color.red : Color.orange)

                VStack(alignment: .leading, spacing: 2) {
                    Text("破坏神超频 (37W)")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(
                        supportsDiablo
                            ? "全速满载制冷，适合高负载剪辑或大型编译"
                            : "供电功率不足，请使用 ≥45W 独立充电头"
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(supportsDiablo ? Color.secondary : Color.orange)
                }

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { appState.manualDiablo && supportsDiablo },
                        set: { appState.setManualDiabloEnabled($0) }
                    )
                )
                .liquidGlassSwitch(tint: .red, hidesLabel: true)
                .disabled(!supportsDiablo)
            }
            .padding(12)
            .insetSurface(
                cornerRadius: 14,
                tint: (appState.manualDiablo && supportsDiablo) ? .red : nil
            )
        }
    }

    private var firmwareAIPanel: some View {
        let telemetry = appState.bleManager.telemetry
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.cyan.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "cpu.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.cyan)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("散热器内置冷板恒温 AI")
                        .font(.system(size: 14, weight: .semibold))
                    Text("散热器内置约 15–16°C 冷板恒温控制：机身升温自动加力至 27W，冷板低于 15°C 自动降为 1–2W 纯吹风回温，风扇与灯效持续开启。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetSurface(cornerRadius: 14, tint: .cyan)

            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.cyan)
                Text(
                    telemetry.isFirmwareAIActive
                        ? "固件 AI 已在散热器端接管运行（当前 \(telemetry.watts.map { "\($0)W" } ?? "--W") · \(telemetry.fanRPM.map { "\($0) RPM" } ?? "-- RPM")）"
                        : "开启制冷开关后将由散热器内置传感器自主调温"
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    /// 3. Two Most-Used Everyday Switch Rows (防结露保护 + 2-Row RGB Studio — Zero Truncation!)
    private var quickTogglesCard: some View {
        VStack(spacing: 0) {
            // Row A: Anti-Condensation Master Switch
            HStack(spacing: 12) {
                Image(systemName: "drop.halffull")
                    .font(.system(size: 16))
                    .foregroundStyle(appState.antiCondensationEnabled ? Color.cyan : Color.secondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("防结露保护")
                        .font(.system(size: 14, weight: .semibold))
                    Text(appState.protectionShortSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(appState.antiCondensationEnabled ? Color.secondary : Color.orange)
                }

                Spacer()

                Button {
                    appState.selectedTab = .safety
                } label: {
                    HStack(spacing: 2) {
                        Text("设置")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.trailing, 6)

                Toggle("", isOn: $appState.antiCondensationEnabled)
                    .liquidGlassSwitch(tint: .blue, hidesLabel: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()
                .padding(.horizontal, 16)

            // Row B: RGB Ambient Light Switch + Clean 2-Row Selector (Zero `...` truncation!)
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    Image(systemName: "lightbulb.led.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(rgbIconTint)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("RGB 氛围灯")
                            .font(.system(size: 14, weight: .semibold))
                        Text(appState.isRGBEnabled ? "当前灯效：\(appState.rgbModeKind.displayName)" : "已关闭灯光，暗光办公更专注")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { appState.isRGBEnabled },
                            set: { appState.isRGBEnabled = $0 }
                        )
                    )
                    .liquidGlassSwitch(tint: .indigo, hidesLabel: true)
                }

                if appState.isRGBEnabled {
                    // Sub-row 1: Full-width sliding Liquid Glass segmented control for all 4 RGB modes
                    LiquidGlassSegmentedControl(
                        items: RGBPresetKind.litModes.map {
                            .init($0, title: $0.displayName)
                        },
                        selection: $appState.rgbModeKind,
                        tint: .indigo,
                        height: 30
                    )
                    .padding(.leading, 36)

                    // Sub-row 2: Color swatches + native ColorPicker (only for Mono Breath / Solid)
                    if appState.rgbModeKind.usesCustomColor {
                        HStack(spacing: 8) {
                            Text("灯光颜色")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            colorDot("炽焰红", r: 255, g: 35, b: 48)
                            colorDot("冰川蓝", r: 0, g: 185, b: 255)
                            colorDot("极光绿", r: 30, g: 220, b: 130)
                            colorDot("赛博紫", r: 165, g: 75, b: 255)
                            colorDot("纯白", r: 255, g: 255, b: 255)
                            ColorPicker("", selection: $appState.rgbColor, supportsOpacity: false)
                                .labelsHidden()
                                .controlSize(.small)
                        }
                        .padding(.leading, 36)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .surfaceCard(cornerRadius: 20)
    }

    /// Ensures near-white RGB colors remain legible against Light Mode cards instead of disappearing.
    private var rgbIconTint: Color {
        guard appState.isRGBEnabled else { return .secondary }
        guard let display = appState.activeRGBDisplayColor else { return .cyan }
        if colorScheme == .light, let ns = NSColor(display).usingColorSpace(.sRGB) {
            let luminance = 0.2126 * ns.redComponent + 0.7152 * ns.greenComponent + 0.0722 * ns.blueComponent
            if luminance > 0.82 {
                return .indigo
            }
        }
        return display
    }

    private func colorDot(_ name: String, r: UInt8, g: UInt8, b: UInt8) -> some View {
        Button {
            appState.setRGBPresetColor(r: r, g: g, b: b)
        } label: {
            Circle()
                .fill(Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255))
                .frame(width: 20, height: 20)
                .overlay(
                    Circle().strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.18),
                        lineWidth: 1.0
                    )
                )
        }
        .buttonStyle(.plain)
        .help(name)
    }

    // MARK: - Clean Live Trend Chart Card

    private var liveTrendCard: some View {
        let history = appState.telemetryHistory
        let activeFloor = appState.latestOutput?.dewPointEvaluation.effectiveFloorC
            ?? appState.effectiveFloorSummary.floorC

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("实时温度趋势")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                HStack(spacing: 14) {
                    legendDot(color: .indigo, label: "Mac 温度")
                    legendDot(color: .cyan, label: "冷板温度")
                    if appState.antiCondensationEnabled {
                        legendDot(color: .orange, label: "防结露底线 \(Int(activeFloor.rounded()))°C")
                    }
                }
                .font(.system(size: 12))
            }

            if history.count < 2 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在收集实时温度数据…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 145)
            } else {
                Chart {
                    if appState.antiCondensationEnabled {
                        RuleMark(y: .value("防结露底线", activeFloor))
                            .foregroundStyle(.orange.opacity(0.75))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }

                    ForEach(history) { point in
                        AreaMark(
                            x: .value("时间", point.timestamp),
                            y: .value("Mac 温度", point.macTempC)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.indigo.opacity(0.20), Color.indigo.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("时间", point.timestamp),
                            y: .value("Mac 温度", point.macTempC),
                            series: .value("曲线", "Mac")
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(.indigo)
                        .lineStyle(StrokeStyle(lineWidth: 2.2))

                        if let plate = point.plateTempC {
                            LineMark(
                                x: .value("时间", point.timestamp),
                                y: .value("冷板温度", plate),
                                series: .value("曲线", "冷板")
                            )
                            .interpolationMethod(.catmullRom)
                            .foregroundStyle(.cyan)
                            .lineStyle(StrokeStyle(lineWidth: 2.2))
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 20, 40, 60, 80, 100]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(Color.primary.opacity(0.1))
                        AxisValueLabel {
                            if let temp = value.as(Double.self) {
                                Text("\(Int(temp))°")
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisValueLabel(format: .dateTime.minute().second())
                            .font(.system(size: 11))
                    }
                }
                .chartYScale(domain: -5...100)
                .clipped()
                .frame(height: 155)
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Hybrid 3D / 2D Hero Stage (Interactive SceneKit 3D + Refined 2D Compact Fallback)

private struct CoolerHeroStageView: View {
    let model: CoolerModelDescriptor
    let colorway: CoolerColorway
    let visualMode: HeroVisualMode
    let supportsInteractive3D: Bool
    let rgbModeKind: RGBPresetKind
    let rgbColor: Color
    let rpm: Int
    let isCooling: Bool
    let isDiablo: Bool
    let lowPower3D: Bool

    @State private var resetToken: Int = 0
    @State private var isUserRotated: Bool = false
    @State private var isStageWindowActiveVisible: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isShowing3D: Bool {
        visualMode == .interactive3D && supportsInteractive3D
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if isShowing3D {
                    interactive3DStage
                        .transition(.opacity)
                } else {
                    compact2DStage
                        .transition(.opacity)
                }
            }
            .frame(width: 230, height: 230)
            .overlay(alignment: .topTrailing) {
                if isShowing3D && isUserRotated {
                    Button {
                        resetToken &+= 1
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .surfaceCapsuleButton(height: 24, isCircle: true)
                    .help("双击或点击复位标准视角")
                    .padding(4)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .animation(.easeInOut(duration: 0.20), value: isShowing3D)
            .animation(.easeInOut(duration: 0.18), value: isUserRotated)
            .onChange(of: isShowing3D) { _, showing3D in
                if !showing3D {
                    isUserRotated = false
                } else {
                    isStageWindowActiveVisible = false
                }
            }

            if supportsInteractive3D {
                HStack(spacing: 4) {
                    Image(systemName: isShowing3D ? "rotate.3d" : "leaf")
                        .font(.system(size: 9.5, weight: .medium))
                    Text(isShowing3D ? "拖拽可 360° 旋转 · 双击复位" : "2D 精简视图 · 极低能耗预览")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary.opacity(0.75))
                .frame(height: 14)
                .animation(.easeInOut(duration: 0.18), value: isShowing3D)
            }
        }
    }

    private var interactive3DStage: some View {
        ZStack {
            if rgbModeKind != .off {
                Circle()
                    .fill(auraBrush)
                    .frame(width: 174, height: 174)
                    .blur(radius: 30)
                    .opacity(colorScheme == .dark ? 0.22 : 0.15)
                    .allowsHitTesting(false)
            } else if isDiablo {
                Circle()
                    .fill(Color.red)
                    .frame(width: 168, height: 168)
                    .blur(radius: 30)
                    .opacity(colorScheme == .dark ? 0.18 : 0.12)
                    .allowsHitTesting(false)
            }

            Cooler3DStageView(
                colorway: colorway,
                rgbModeKind: rgbModeKind,
                rgbColor: rgbColor,
                rpm: rpm,
                isCooling: isCooling,
                isDiablo: isDiablo,
                lowPowerMode: lowPower3D,
                resetToken: resetToken,
                isUserRotated: $isUserRotated
            )
            .frame(width: 226, height: 226)
            .help("拖拽可 360° 旋转 · 双击复位")
        }
        .frame(width: 230, height: 230)
    }

    private var compact2DStage: some View {
        let artworkAccent: Color = {
            switch rgbModeKind {
            case .off: return .cyan
            case .rainbow, .colorBreath: return .cyan
            case .monoBreath, .solid: return rgbColor
            }
        }()

        return TimelineView(
            .animation(
                minimumInterval: 1.0 / 30.0,
                paused: !isStageWindowActiveVisible || !shouldAnimate2D || reduceMotion
            )
        ) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let breathFactor = (rgbModeKind == .monoBreath || rgbModeKind == .colorBreath)
                ? (0.45 + 0.55 * (0.5 + 0.5 * sin(t * 2.4)))
                : 1.0
            let rotorSpeedDegPerSec: Double = {
                guard isCooling || rpm > 100 else { return 0 }
                let effectiveRPM = max(Double(rpm), isDiablo ? 6500 : 3500)
                return (effectiveRPM / 6500.0) * 180.0
            }()
            let rotorAngle = Angle.degrees((t * rotorSpeedDegPerSec).truncatingRemainder(dividingBy: 360.0))

            ZStack {
                if rgbModeKind != .off {
                    Circle()
                        .fill(auraBrush)
                        .frame(width: 184, height: 184)
                        .blur(radius: 26)
                        .opacity(0.28 * breathFactor)
                }

                Circle()
                    .fill(.clear)
                    .frame(width: 202, height: 202)
                    .liquidGlassCircle(tint: isDiablo ? .red.opacity(0.20) : nil)

                if rgbModeKind != .off {
                    Circle()
                        .stroke(auraStroke, lineWidth: 3)
                        .frame(width: 194, height: 194)
                        .rotationEffect(
                            (rgbModeKind == .rainbow || rgbModeKind == .colorBreath)
                                ? Angle.degrees((t * 36).truncatingRemainder(dividingBy: 360))
                                : .zero
                        )
                        .opacity(0.82 * breathFactor)
                }

                if isCooling || rpm > 100 {
                    Circle()
                        .stroke(
                            (isDiablo ? Color.red : Color.cyan).opacity(0.55),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [14, 18])
                        )
                        .frame(width: 210, height: 210)
                        .rotationEffect(rotorAngle)
                }

                CoolerArtworkView(
                    model: model,
                    colorway: colorway,
                    accentColor: artworkAccent,
                    isLit: rgbModeKind != .off,
                    isDiablo: isDiablo,
                    showModelBadge: true,
                    size: 162
                )
                .id("\(model.id)-\(colorway.rawValue)")
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .animation(.easeInOut(duration: 0.24), value: colorway)
            }
            .frame(width: 230, height: 230)
        }
        .background {
            WindowStageVisibilityObserver(isActiveAndVisible: $isStageWindowActiveVisible)
                .allowsHitTesting(false)
        }
    }

    private var shouldAnimate2D: Bool {
        isCooling || rpm > 100 || rgbModeKind == .rainbow || rgbModeKind == .colorBreath || rgbModeKind == .monoBreath
    }

    private var auraBrush: AnyShapeStyle {
        switch rgbModeKind {
        case .off:
            return AnyShapeStyle(Color.clear)
        case .rainbow, .colorBreath:
            return AnyShapeStyle(
                AngularGradient(
                    colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                    center: .center
                )
            )
        case .monoBreath, .solid:
            return AnyShapeStyle(rgbColor)
        }
    }

    private var auraStroke: AnyShapeStyle {
        if isDiablo && rgbModeKind == .off {
            return AnyShapeStyle(Color.red.opacity(0.7))
        }
        return auraBrush
    }
}

// MARK: - Zero-CLS Inline Visual Switcher Strip (Colorway + 3D/2D Mode)

private struct HeroVisualControlStrip: View {
    let supportsColorway: Bool
    let supportsInteractive3D: Bool
    let selectedColorway: CoolerColorway
    let onSelectColorway: (CoolerColorway) -> Void
    @Binding var visualMode: HeroVisualMode

    @Namespace private var colorwayNamespace
    @Namespace private var modeNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if supportsColorway {
                colorwayPillGroup
            }
            if supportsColorway && supportsInteractive3D {
                Spacer(minLength: 4)
            }
            if supportsInteractive3D {
                visualModePillGroup
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28)
    }

    private var colorwayPillGroup: some View {
        HStack(spacing: 2) {
            ForEach(CoolerColorway.allCases) { colorway in
                let isSelected = (selectedColorway == colorway)
                Button {
                    guard selectedColorway != colorway else { return }
                    withAnimation(toggleAnimation) {
                        onSelectColorway(colorway)
                    }
                } label: {
                    HStack(spacing: 4.5) {
                        colorwaySwatchDot(for: colorway)
                        Text(colorway.displayName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 9)
                    .frame(minWidth: 66, minHeight: 23, maxHeight: 23)
                    .background {
                        if isSelected {
                            selectedPillBackground(tint: colorway == .frostWhite ? .blue : nil)
                                .matchedGeometryEffect(id: "activeColorwayPill", in: colorwayNamespace)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help("切换机身外观为\(colorway.displayName)")
            }
        }
        .padding(2.5)
        .background { trackBackground }
    }

    private var visualModePillGroup: some View {
        HStack(spacing: 2) {
            ForEach(HeroVisualMode.allCases) { mode in
                let isSelected = (visualMode == mode)
                Button {
                    guard visualMode != mode else { return }
                    withAnimation(toggleAnimation) {
                        visualMode = mode
                    }
                } label: {
                    Text(mode.compactName)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 36, minHeight: 23, maxHeight: 23)
                        .background {
                            if isSelected {
                                selectedPillBackground(tint: .cyan)
                                    .matchedGeometryEffect(id: "activeModePill", in: modeNamespace)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(mode == .interactive3D ? "3D 互动模型（支持 360° 拖拽与实时灯效）" : "2D 精简视图（极低功耗）")
            }
        }
        .padding(2.5)
        .background { trackBackground }
    }

    private func colorwaySwatchDot(for colorway: CoolerColorway) -> some View {
        Circle()
            .fill(
                colorway == .carbonBlack
                    ? AnyShapeStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.24, green: 0.26, blue: 0.31),
                                Color(red: 0.13, green: 0.15, blue: 0.18),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    : AnyShapeStyle(Color(red: 0.95, green: 0.96, blue: 0.97))
            )
            .frame(width: 8.5, height: 8.5)
            .overlay {
                Circle()
                    .strokeBorder(
                        colorway == .frostWhite
                            ? Color(red: 0.24, green: 0.53, blue: 0.98).opacity(colorScheme == .dark ? 0.85 : 0.72)
                            : (colorScheme == .dark ? Color.white.opacity(0.42) : Color.black.opacity(0.28)),
                        lineWidth: colorway == .frostWhite ? 1.0 : 0.75
                    )
            }
    }

    private var trackBackground: some View {
        Capsule(style: .continuous)
            .fill(colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.048))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06),
                        lineWidth: 0.75
                    )
            }
    }

    private func selectedPillBackground(tint: Color?) -> some View {
        let shape = Capsule(style: .continuous)
        return shape
            .fill(
                colorScheme == .dark
                    ? (tint?.opacity(0.22) ?? Color.white.opacity(0.16))
                    : Color.white
            )
            .overlay {
                shape.strokeBorder(
                    tint?.opacity(colorScheme == .dark ? 0.44 : 0.30)
                        ?? (colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.08)),
                    lineWidth: 0.75
                )
            }
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.08),
                radius: colorScheme == .dark ? 2.5 : 2.0,
                y: 1
            )
    }

    private var toggleAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.80)
    }
}

// MARK: - Self-Contained Window Visibility, Occlusion & App-Active Observer (Zero Background 2D Animation)

private struct WindowStageVisibilityObserver: NSViewRepresentable {
    @Binding var isActiveAndVisible: Bool

    func makeNSView(context: Context) -> VisibilityTrackingNSView {
        let view = VisibilityTrackingNSView()
        let binding = _isActiveAndVisible
        view.onVisibilityChanged = { visible in
            DispatchQueue.main.async {
                if binding.wrappedValue != visible {
                    binding.wrappedValue = visible
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: VisibilityTrackingNSView, context: Context) {
        let binding = _isActiveAndVisible
        nsView.onVisibilityChanged = { visible in
            DispatchQueue.main.async {
                if binding.wrappedValue != visible {
                    binding.wrappedValue = visible
                }
            }
        }
    }

    static func dismantleNSView(_ nsView: VisibilityTrackingNSView, coordinator: ()) {
        nsView.tearDown()
    }
}

private final class VisibilityTrackingNSView: NSView {
    var onVisibilityChanged: ((Bool) -> Void)?

    private var windowObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var lastReported: Bool?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    var isStageActiveAndVisible: Bool {
        guard let window else { return false }
        return window.isVisible
            && !window.isMiniaturized
            && window.occlusionState.contains(.visible)
            && !NSApp.isHidden
            && NSApp.isActive
    }

    private func report(_ value: Bool) {
        guard lastReported != value else { return }
        lastReported = value
        onVisibilityChanged?(value)
    }

    private func refreshState() {
        report(isStageActiveAndVisible)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            removeWindowObservers()
            report(false)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installAppObserversIfNeeded()
        installWindowObservers(for: window)
        refreshState()

        DispatchQueue.main.async { [weak self] in
            self?.refreshState()
        }
    }

    private func installAppObserversIfNeeded() {
        guard appObservers.isEmpty else { return }
        let center = NotificationCenter.default

        let hideObs = center.addObserver(
            forName: NSApplication.didHideNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.report(false)
        }

        let unhideObs = center.addObserver(
            forName: NSApplication.didUnhideNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.refreshState()
        }

        let resignActiveObs = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.report(false)
        }

        let becomeActiveObs = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            self?.refreshState()
        }

        appObservers = [hideObs, unhideObs, resignActiveObs, becomeActiveObs]
    }

    private func installWindowObservers(for targetWindow: NSWindow?) {
        removeWindowObservers()
        guard let targetWindow else { return }
        let center = NotificationCenter.default

        let occlusionObs = center.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.refreshState()
        }

        let willMiniObs = center.addObserver(
            forName: NSWindow.willMiniaturizeNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.report(false)
        }

        let didDeminiObs = center.addObserver(
            forName: NSWindow.didDeminiaturizeNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.refreshState()
        }

        let willCloseObs = center.addObserver(
            forName: NSWindow.willCloseNotification,
            object: targetWindow,
            queue: .main
        ) { [weak self] _ in
            self?.report(false)
        }

        windowObservers = [occlusionObs, willMiniObs, didDeminiObs, willCloseObs]
    }

    private func removeWindowObservers() {
        let center = NotificationCenter.default
        for observer in windowObservers {
            center.removeObserver(observer)
        }
        windowObservers.removeAll()
    }

    private func removeAllObservers() {
        removeWindowObservers()
        let center = NotificationCenter.default
        for observer in appObservers {
            center.removeObserver(observer)
        }
        appObservers.removeAll()
    }

    func tearDown() {
        removeAllObservers()
        onVisibilityChanged = nil
        lastReported = nil
    }

    deinit {
        let center = NotificationCenter.default
        for observer in windowObservers {
            center.removeObserver(observer)
        }
        for observer in appObservers {
            center.removeObserver(observer)
        }
    }
}
