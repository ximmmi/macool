import MacoolCore
import SwiftUI

struct SafetyCenterView: View {
    @ObservedObject var appState: AppState
    @State private var showAdvancedDewOptions = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader
                antiCondensationCoreCard
                automationCard
                appearancePreferencesCard
                advancedDewPointDisclosureCard
            }
            .padding(22)
        }
    }

    // MARK: - Page Header

    private var pageHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("安全与设置")
                    .font(.system(size: 22, weight: .bold))
                Text("简单开启防结露保护与自动关机，日常使用完全省心。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复默认") {
                appState.resetSafetyToDefaults()
            }
            .liquidGlassButton()
        }
    }

    // MARK: - Card 1: Effortless Anti-Condensation Core Card (-5°C ... 35°C)

    private var antiCondensationCoreCard: some View {
        let eval = appState.latestOutput?.dewPointEvaluation
        let activeFloor = eval?.effectiveFloorC ?? appState.effectiveFloorSummary.floorC
        let plateC = appState.bleManager.telemetry.coldPlateC.map(Double.init)

        return VStack(alignment: .leading, spacing: 18) {
            // Big Top Master Liquid Glass Switch
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill((appState.antiCondensationEnabled ? Color.cyan : Color.secondary).opacity(0.15))
                        .frame(width: 42, height: 42)
                    Image(systemName: "drop.halffull")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(appState.antiCondensationEnabled ? Color.cyan : Color.secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("开启防结露保护")
                        .font(.system(size: 16, weight: .bold))
                    Text("冷板温度过低时自动降档或暂停，防止 Mac 铝壳凝结水珠。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("", isOn: $appState.antiCondensationEnabled)
                    .controlSize(.large)
                    .liquidGlassSwitch(tint: .blue, hidesLabel: true)
            }

            if appState.antiCondensationEnabled {
                Divider()

                // 3-Option Strength Cards (Invariant Size, Sliding Liquid Glass Highlight)
                VStack(alignment: .leading, spacing: 10) {
                    Text("保护强度")
                        .font(.system(size: 13.5, weight: .semibold))

                    SelectableOptionCardRow(
                        items: ProtectionStrength.allCases.map { strength in
                            .init(
                                strength,
                                title: strength.title,
                                subtitle: strength.subtitle,
                                trailingBadge: "\(Int(strength.floorTempC))°C"
                            )
                        },
                        selection: appState.selectedProtectionStrength,
                        accent: .cyan,
                        spacing: 10,
                        minHeight: 74
                    ) { strength in
                        appState.selectProtectionStrength(strength)
                    }
                }

                // Single Clean Wide-Range Cold-Plate Minimum Slider (-5°C ... 35°C)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Text("冷板最低温度")
                            .font(.system(size: 13.5, weight: .semibold))

                        if !appState.useAmbientDewPointMode {
                            Text("\(Int(appState.simpleFloorTempC.rounded()))°C")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.cyan)
                        }

                        Spacer()

                        // Calm translucent status pill (soft tint + semantic dot + high-contrast primary text)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(livePlateStatusColor(plateC: plateC, zone: eval?.zone))
                                .frame(width: 7, height: 7)
                            Text(livePlateStatusText(plateC: plateC, zone: eval?.zone))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .liquidGlassCapsule(
                            tint: livePlateStatusColor(plateC: plateC, zone: eval?.zone).opacity(0.18)
                        )
                    }

                    if appState.useAmbientDewPointMode {
                        HStack {
                            Text("已开启高级温湿度自动计算，当前生效底线：\(String(format: "%.1f°C", activeFloor))")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("切回简洁滑块") {
                                appState.useAmbientDewPointMode = false
                            }
                            .surfaceCapsuleButton(height: 28, horizontalPadding: 12)
                        }
                        .padding(10)
                        .insetSurface(cornerRadius: 12)
                    } else {
                        HStack(spacing: 12) {
                            Text("-5°C")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 38, alignment: .leading)

                            LiquidGlassSlider(
                                value: $appState.simpleFloorTempC,
                                in: -5...35,
                                step: 1,
                                tint: .blue
                            )

                            Text("35°C")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(width: 38, alignment: .trailing)
                        }
                    }

                    // Clean horizontal safety meter bar (-5°C ... 40°C)
                    safetyScaleBar(floorC: activeFloor, plateC: plateC, zone: eval?.zone)

                    if let warning = eval?.floorWarning ?? appState.effectiveFloorSummary.warning {
                        Label(warning, systemImage: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                // Idle & Anti-Condensation Keep-Alive Behavior Selector
                VStack(alignment: .leading, spacing: 10) {
                    Text("低温 / 防结露待机方式")
                        .font(.system(size: 13.5, weight: .semibold))

                    LiquidGlassSegmentedControl(
                        items: IdleBehavior.allCases.map {
                            .init($0, title: $0.displayName)
                        },
                        selection: $appState.idleBehavior,
                        tint: .cyan,
                        height: 32
                    )

                    Text(appState.idleBehavior.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text("防结露软件保护已关闭。潮湿环境下长时间高档位运行可能导致机身凝结水珠，请注意观察。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .insetSurface(cornerRadius: 12, tint: .orange)
            }
        }
        .padding(20)
        .surfaceCard(cornerRadius: 20)
    }

    private func livePlateStatusText(plateC: Double?, zone: CondensationZone?) -> String {
        guard let plateC else { return "未连接散热器" }
        let p = Int(plateC.rounded())
        switch zone {
        case .trip: return "当前冷板 \(p)°C · 防结露控温中"
        case .cooldownLockout: return "当前冷板 \(p)°C · 回温防潮中"
        case .caution: return "当前冷板 \(p)°C · 接近底线"
        case .normal, nil: return "当前冷板 \(p)°C · 安全"
        }
    }

    private func livePlateStatusColor(plateC: Double?, zone: CondensationZone?) -> Color {
        guard plateC != nil else { return .secondary }
        switch zone {
        case .trip, .cooldownLockout: return .cyan
        case .caution: return .teal
        case .normal, nil: return .green
        }
    }

    private func safetyScaleBar(floorC: Double, plateC: Double?, zone: CondensationZone?) -> some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                // Domain: -5°C ... 40°C (span 45°C)
                let pos: (Double) -> CGFloat = { temp in
                    CGFloat(min(max((temp + 5.0) / 45.0, 0), 1)) * w
                }
                let floorX = pos(floorC)

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.cyan.opacity(0.22))
                        .frame(width: max(0, floorX), height: 10)

                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.green.opacity(0.26))
                        .frame(width: max(0, w - floorX), height: 10)
                        .offset(x: floorX)

                    Rectangle()
                        .fill(Color.blue)
                        .frame(width: 2.5, height: 18)
                        .offset(x: max(0, floorX - 1.25))

                    if let plateC {
                        Circle()
                            .fill(livePlateStatusColor(plateC: plateC, zone: zone))
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .shadow(radius: 3)
                            .offset(x: min(max(pos(plateC) - 7, 0), max(0, w - 14)))
                    }
                }
                .frame(height: 18)
                .animation(.spring(response: 0.36, dampingFraction: 0.80), value: floorC)
                .animation(.spring(response: 0.36, dampingFraction: 0.80), value: plateC)
            }
            .frame(height: 18)

            HStack {
                Text("-5°C 极限低温")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("最低底线 \(Int(floorC.rounded()))°C")
                    .foregroundStyle(.cyan)
                    .monospacedDigit()
                Spacer()
                Text("40°C 安全区")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
        }
    }

    // MARK: - Card 2: Effortless Automation Switches

    private var automationCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("省心自动化")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            switchRow(
                icon: "moon.zzz.fill",
                tint: .indigo,
                title: "电脑睡眠 / 关机时自动关闭制冷",
                subtitle: "合盖休眠前立刻停止制冷，避免无人看管时结露",
                isOn: $appState.autoTurnOffOnSleep
            )

            Divider().padding(.horizontal, 20)

            switchRow(
                icon: "power",
                tint: .blue,
                title: "退出 App 时关闭制冷",
                subtitle: "退出本应用前自动向散热器发送关闭指令",
                isOn: $appState.turnOffOnQuit
            )

            Divider().padding(.horizontal, 20)

            switchRow(
                icon: "sunrise.fill",
                tint: .orange,
                title: "开机自动启动",
                subtitle: "登录 macOS 后自动在后台守护机身温度",
                isOn: Binding(
                    get: { appState.launchAtLoginEnabled },
                    set: { appState.toggleLaunchAtLogin($0) }
                )
            )

            if let err = appState.launchAtLoginError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
            }
        }
        .surfaceCard(cornerRadius: 20)
    }

    private func switchRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .liquidGlassSwitch(tint: .blue, hidesLabel: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Card 3: Appearance & Display Preferences (Hybrid 3D/2D + Colorway + Low-Power 3D)

    private var appearancePreferencesCard: some View {
        let model = appState.activeDeviceModel
        let is3DActive = appState.heroVisualMode == .interactive3D && model.supportsInteractive3D

        return VStack(alignment: .leading, spacing: 0) {
            Text("外观与显示偏好")
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

            // Row 1: Hero Visual Mode (3D Interactive vs 2D Compact)
            HStack(spacing: 12) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.cyan)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("主界面展示模式")
                        .font(.system(size: 13.5, weight: .medium))
                    Text(
                        model.supportsInteractive3D
                            ? "3D 互动支持 360° 拖拽与实时灯效，2D 精简极致省电"
                            : "当前设备型号仅支持 2D 精简视图"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                LiquidGlassSegmentedControl(
                    items: HeroVisualMode.allCases.map {
                        .init($0, title: $0.displayName)
                    },
                    selection: $appState.heroVisualMode,
                    tint: .cyan,
                    height: 30
                )
                .frame(width: 196)
                .disabled(!model.supportsInteractive3D)
                .opacity(model.supportsInteractive3D ? 1.0 : 0.5)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().padding(.horizontal, 20)

            // Row 2: Cooler Colorway (Carbon Black vs Frost White)
            HStack(spacing: 12) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 15))
                    .foregroundStyle(.blue)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("机身外观配色")
                        .font(.system(size: 13.5, weight: .medium))
                    Text(
                        model.supportsColorwaySelection
                            ? "同步更新主界面预览、侧边栏图标与菜单栏缩略图"
                            : "当前设备型号仅提供默认配色"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                LiquidGlassSegmentedControl(
                    items: CoolerColorway.allCases.map {
                        .init($0, title: $0.displayName)
                    },
                    selection: Binding(
                        get: { appState.activeColorway },
                        set: { appState.setActiveColorway($0) }
                    ),
                    tint: .blue,
                    height: 30
                )
                .frame(width: 196)
                .disabled(!model.supportsColorwaySelection)
                .opacity(model.supportsColorwaySelection ? 1.0 : 0.5)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().padding(.horizontal, 20)

            // Row 3: Low-Power 3D Visuals
            HStack(spacing: 12) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(is3DActive ? Color.teal : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("3D 低功耗节能模式")
                            .font(.system(size: 13.5, weight: .medium))
                        if !is3DActive {
                            Text("仅 3D 模式生效")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.14)))
                        }
                    }
                    Text("关闭环境光遮蔽并将帧率限制在 30 FPS，画面静止或窗口隐藏时自动休眠以降低 GPU 占用")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle("", isOn: $appState.lowPower3DVisuals)
                    .liquidGlassSwitch(tint: .teal, hidesLabel: true)
                    .disabled(!is3DActive)
            }
            .opacity(is3DActive ? 1.0 : 0.56)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .surfaceCard(cornerRadius: 20)
    }

    // MARK: - Card 4: Collapsed Advanced Options DisclosureGroup

    private var advancedDewPointDisclosureCard: some View {
        let eval = appState.latestOutput?.dewPointEvaluation
        let dewC = eval?.dewPointC ?? appState.effectiveFloorSummary.dewPointC
        let prot = appState.bleManager.telemetry.protectionConfig

        return DisclosureGroup(isExpanded: $showAdvancedDewOptions) {
            VStack(alignment: .leading, spacing: 16) {
                Divider()
                    .padding(.top, 8)

                Toggle(isOn: $appState.useAmbientDewPointMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("按室内温度与湿度自动计算防结露底线")
                            .font(.system(size: 13, weight: .medium))
                        Text("开启后将根据室内露点温度动态设定最低冷板温度。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .liquidGlassSwitch(tint: .blue)

                if appState.useAmbientDewPointMode {
                    HStack {
                        Text("室内环境预设")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Picker("", selection: $appState.selectedPresetKind) {
                            ForEach(HumidityPresetKind.allCases) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }

                    if appState.selectedPresetKind == .custom {
                        HStack(spacing: 20) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("室内温度").font(.system(size: 12))
                                    Spacer()
                                    Text(String(format: "%.1f°C", appState.customAmbientC))
                                        .font(.system(size: 12, weight: .semibold))
                                        .monospacedDigit()
                                }
                                LiquidGlassSlider(value: $appState.customAmbientC, in: 10...40, step: 0.5, tint: .cyan, compact: true)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("相对湿度").font(.system(size: 12))
                                    Spacer()
                                    Text("\(Int(appState.customHumidityPercent.rounded()))%")
                                        .font(.system(size: 12, weight: .semibold))
                                        .monospacedDigit()
                                }
                                LiquidGlassSlider(value: $appState.customHumidityPercent, in: 20...95, step: 1, tint: .cyan, compact: true)
                            }
                        }
                    }

                    if let dewC {
                        Text("当前估算室内露点：\(String(format: "%.1f°C", dewC))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 18),
                        GridItem(.flexible(), spacing: 18),
                    ],
                    spacing: 12
                ) {
                    advancedSlider(
                        title: "安全裕量加成",
                        valueText: String(format: "+%.1f°C", appState.dewPointConfig.safetyMarginC),
                        value: Binding(
                            get: { appState.dewPointConfig.safetyMarginC },
                            set: { var c = appState.dewPointConfig; c.safetyMarginC = $0; appState.dewPointConfig = c }
                        ),
                        range: 1.0...8.0,
                        step: 0.5
                    )

                    advancedSlider(
                        title: "自动模式最低底线",
                        valueText: String(format: "%.1f°C", appState.dewPointConfig.minimumFloorC),
                        value: Binding(
                            get: { appState.dewPointConfig.minimumFloorC },
                            set: { var c = appState.dewPointConfig; c.minimumFloorC = $0; appState.dewPointConfig = c }
                        ),
                        range: -5.0...35.0,
                        step: 0.5
                    )

                    advancedSlider(
                        title: "提前预警温差带",
                        valueText: String(format: "+%.1f°C", appState.dewPointConfig.cautionBandC),
                        value: Binding(
                            get: { appState.dewPointConfig.cautionBandC },
                            set: { var c = appState.dewPointConfig; c.cautionBandC = $0; appState.dewPointConfig = c }
                        ),
                        range: 0.5...6.0,
                        step: 0.5
                    )

                    advancedSlider(
                        title: "触发保护后等待恢复",
                        valueText: "\(Int(appState.dewPointConfig.lockoutRecoverySeconds)) 秒",
                        value: Binding(
                            get: { appState.dewPointConfig.lockoutRecoverySeconds },
                            set: { var c = appState.dewPointConfig; c.lockoutRecoverySeconds = $0; appState.dewPointConfig = c }
                        ),
                        range: 5...120,
                        step: 5
                    )
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("硬件内置过热与过冷保护")
                            .font(.system(size: 13, weight: .medium))
                        Text("散热器固件自带的底层硬件保护，建议始终保持开启。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let prot, !(prot.masterSwitch && prot.highTempWarningEnable && prot.lowTempWarningEnable) {
                        Button("恢复开启") {
                            appState.bleManager.setProtectionConfig(.defaultEnabled)
                        }
                        .controlSize(.small)
                        .liquidGlassButton(prominent: true, tint: .blue)
                        .disabled(!appState.bleManager.connectionState.isConnected)
                    } else {
                        Text(appState.bleManager.connectionState.isConnected ? "已开启" : "连接后同步")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(appState.bleManager.connectionState.isConnected ? Color.green : Color.secondary)
                    }
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.below.rectangle")
                    .foregroundStyle(.secondary)
                Text("高级选项：按室温与湿度计算露点")
                    .font(.system(size: 13.5, weight: .semibold))
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func advancedSlider(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
            }
            LiquidGlassSlider(value: value, in: range, step: step, tint: .cyan, compact: true)
        }
    }
}
