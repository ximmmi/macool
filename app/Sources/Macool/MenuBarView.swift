import AppKit
import MacoolCore
import SwiftUI

/// Effortless Zero-CLS quick-control popover triggered when clicking the minimalist menu bar icon.
struct MenuBarView: View {
    @ObservedObject var appState: AppState

    private var isRegulatingDew: Bool {
        guard appState.antiCondensationEnabled,
              let zone = appState.latestOutput?.dewPointEvaluation.zone
        else { return false }
        return zone == .trip || zone == .cooldownLockout
    }

    var body: some View {
        VStack(spacing: 10) {
            topPowerHeader
            userPausedStripIfNeeded
            threeNumberBar
            quickControlsSurface
            footerActions
        }
        .padding(12)
        .frame(width: 320)
        .background {
            AmbientLiquidBackdrop(
                mood: appState.ambientMood,
                customAccent: appState.activeRGBDisplayColor
            )
            .opacity(0.32)
        }
        .onAppear {
            appState.notifyMenuBarPopoverOpenChanged(true)
        }
        .onDisappear {
            appState.notifyMenuBarPopoverOpenChanged(false)
        }
    }

    // MARK: - Top Header with iOS 26 Liquid Glass Power Switch & Inline Steady-State Status

    private var topPowerHeader: some View {
        HStack(spacing: 10) {
            CoolerArtworkView(
                model: appState.activeDeviceModel,
                colorway: appState.activeColorway,
                accentColor: appState.activeRGBDisplayColor ?? .cyan,
                isLit: appState.isRGBEnabled,
                isDiablo: appState.isDiabloActive,
                size: 40
            )
            .frame(width: 38, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(appState.activeDeviceTitle)
                    .font(.system(size: 13.5, weight: .bold))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(appState.bleManager.connectionState.displayTitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if isRegulatingDew {
                        Text("· 防结露控温")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.cyan)
                            .lineLimit(1)
                    }
                }

                Text(currentGearSummary)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(currentGearTint)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: $appState.isPowerEnabled)
                .controlSize(.regular)
                .liquidGlassSwitch(
                    tint: appState.isDiabloActive ? .red : .blue,
                    hidesLabel: true
                )
                .help("总制冷开关")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .surfaceCard(
            cornerRadius: 16,
            tint: appState.isPowerEnabled
                ? (appState.isDiabloActive ? .red : .cyan)
                : nil
        )
    }

    private var statusColor: Color {
        switch appState.bleManager.connectionState {
        case .ready: return .green
        case .scanning, .connecting, .discovering: return .blue
        case .yieldedToPhone: return .orange
        case .bluetoothUnavailable: return .red
        case .disconnected, .sleeping: return .secondary
        }
    }

    private var currentGearSummary: String {
        if appState.bleManager.isYieldedToPhone {
            return "当前档位：手机接管中"
        }
        if !appState.bleManager.connectionState.isConnected {
            return appState.isPowerEnabled ? "当前档位：--" : "当前档位：已关闭"
        }
        if !appState.isPowerEnabled {
            return "当前档位：已关闭"
        }
        if appState.isUserPaused {
            return "当前档位：已暂停"
        }
        if let output = appState.latestOutput {
            if output.stage == .breezeWarmup {
                return "当前档位：柔风回温 · 1–2W"
            }
            if output.stage == .firmwareAI {
                return "当前档位：固件 AI 恒温"
            }
            if output.targetDiablo || output.stage == .turboDiablo {
                return "当前档位：破坏神 · 37W"
            }
            if let gearNumber = output.targetGear {
                let gear = CoolerGear.clamped(gearNumber: gearNumber)
                if output.isSoakBackCooldownActive {
                    return "当前档位：\(gear.rawValue) 档 · 散余热"
                }
                return "当前档位：\(gear.rawValue) 档 · \(gear.nominalWatts)W"
            }
            if output.stage == .off {
                return "当前档位：待机关闭"
            }
        }
        switch appState.activeControlStyle {
        case .manual:
            if appState.manualDiablo && appState.bleManager.telemetry.supportsDiabloByPD {
                return "当前档位：破坏神 · 37W"
            }
            let gear = CoolerGear.clamped(gearNumber: appState.manualGear)
            return "当前档位：\(gear.rawValue) 档 · \(gear.nominalWatts)W"
        case .firmwareAI:
            return "当前档位：固件 AI 恒温"
        case .auto:
            return "当前档位：自动匹配中"
        }
    }

    private var currentGearTint: Color {
        if appState.bleManager.isYieldedToPhone {
            return .orange
        }
        if !appState.bleManager.connectionState.isConnected || !appState.isPowerEnabled {
            return .secondary
        }
        if appState.isUserPaused {
            return .orange
        }
        if let output = appState.latestOutput {
            if output.targetDiablo || output.stage == .turboDiablo {
                return .red
            }
            if output.stage == .breezeWarmup || output.stage == .firmwareAI {
                return .cyan
            }
            return .secondary
        }
        if appState.activeControlStyle == .manual && appState.manualDiablo && appState.bleManager.telemetry.supportsDiabloByPD {
            return .red
        }
        if appState.activeControlStyle == .firmwareAI {
            return .cyan
        }
        return .secondary
    }

    // MARK: - Blocking Action Only (Zero-CLS: never pop banner for frequent anti-condensation!)

    @ViewBuilder
    private var userPausedStripIfNeeded: some View {
        if appState.isUserPaused {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                Text("机身按键已暂停")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("恢复") {
                    appState.resumeFromUserPause()
                }
                .controlSize(.small)
                .liquidGlassButton(prominent: true, tint: .orange)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .surfaceCard(cornerRadius: 16, tint: .orange)
        }
    }

    // MARK: - Clean 3-Number Bar (Mac · 冷板 · 功率)

    private var threeNumberBar: some View {
        let thermal = appState.latestThermal
        let t = appState.bleManager.telemetry

        return HStack(spacing: 0) {
            numberColumn(
                title: "Mac",
                value: thermal.map { "\(Int($0.activeMetricEmaC.rounded()))°" } ?? "--°",
                tint: .indigo
            )
            Divider().frame(height: 28)
            numberColumn(
                title: "冷板",
                value: t.coldPlateC.map { "\($0)°" } ?? "--°",
                tint: .cyan
            )
            Divider().frame(height: 28)
            numberColumn(
                title: "功率",
                value: t.watts.map { "\($0) W" } ?? "-- W",
                tint: appState.isDiabloActive ? .red : .blue
            )
        }
        .padding(.vertical, 10)
        .surfaceCard(cornerRadius: 16)
    }

    private func numberColumn(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Quick Mode, Gear / Presets & RGB Switch

    private var quickControlsSurface: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 11) {
                LiquidGlassSegmentedControl(
                    items: ActiveControlStyle.allCases.map {
                        .init($0, title: $0.compactName)
                    },
                    selection: $appState.activeControlStyle,
                    tint: .cyan,
                    height: 30
                )

                switch appState.activeControlStyle {
                case .auto:
                    LiquidGlassSegmentedControl(
                        items: [
                            .init(CurvePreset.quiet, title: "安静"),
                            .init(CurvePreset.balanced, title: "均衡"),
                            .init(CurvePreset.performance, title: "性能"),
                        ],
                        selection: Binding(
                            get: { appState.curveConfig.preset == .custom ? .balanced : appState.curveConfig.preset },
                            set: { appState.applyCurvePreset($0) }
                        ),
                        tint: .blue,
                        height: 28
                    )

                case .manual:
                    let currentGear = CoolerGear.clamped(gearNumber: appState.manualGear)
                    HStack(spacing: 8) {
                        Text(appState.manualDiablo ? "破坏神" : "\(currentGear.rawValue) 档")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .leading)

                        LiquidGlassSlider(
                            value: Binding(
                                get: { Double(appState.manualGear) },
                                set: {
                                    appState.manualDiablo = false
                                    appState.manualGear = Int($0.rounded())
                                }
                            ),
                            in: 0...8,
                            step: 1,
                            tint: appState.manualDiablo ? .red : .blue,
                            compact: true
                        )

                        Button {
                            appState.setManualDiabloEnabled(!appState.manualDiablo)
                        } label: {
                            Image(systemName: "flame.fill")
                        }
                        .controlSize(.small)
                        .liquidGlassButton(
                            prominent: appState.manualDiablo,
                            tint: appState.manualDiablo ? .red : nil,
                            shape: .circle
                        )
                        .disabled(!appState.bleManager.telemetry.supportsDiabloByPD)
                        .help("破坏神 37W 超频")
                    }

                case .firmwareAI:
                    HStack(spacing: 6) {
                        Image(systemName: "cpu.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.cyan)
                        Text("固件 AI 恒温中 · 目标约 15–16°C，亮灯常转")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 3)
                }
            }
            .disabled(!appState.isPowerEnabled)
            .opacity(appState.isPowerEnabled ? 1.0 : 0.52)

            Divider()

            HStack {
                Label("RGB 氛围灯", systemImage: "lightbulb.led.fill")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { appState.isRGBEnabled },
                        set: { appState.isRGBEnabled = $0 }
                    )
                )
                .controlSize(.small)
                .liquidGlassSwitch(tint: .indigo, hidesLabel: true)
            }
        }
        .padding(12)
        .surfaceCard(cornerRadius: 16)
    }

    // MARK: - Footer Actions (Concentric iOS 26 / macOS Tahoe Capsules — Zero Glass-on-Glass Noise)

    private var footerActions: some View {
        VStack(spacing: 8) {
            Button {
                appState.openMainWindow()
            } label: {
                Label("打开控制中心", systemImage: "macwindow")
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            .controlSize(.large)
            .liquidGlassButton(prominent: true, tint: .blue, shape: .capsule)

            HStack(spacing: 8) {
                if appState.bleManager.isYieldedToPhone {
                    Button {
                        appState.bleManager.resumeFromYield()
                    } label: {
                        Label("恢复连接", systemImage: "laptopcomputer")
                    }
                    .surfaceCapsuleButton(tint: .blue, height: 32, fullWidth: true)
                } else {
                    Button {
                        appState.bleManager.yieldToPhone()
                    } label: {
                        Label("让出给手机", systemImage: "iphone.radiowaves.left.and.right")
                    }
                    .surfaceCapsuleButton(height: 32, fullWidth: true)
                }

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出", systemImage: "power")
                }
                .surfaceCapsuleButton(destructive: true, height: 32, horizontalPadding: 14)
            }
        }
    }
}
