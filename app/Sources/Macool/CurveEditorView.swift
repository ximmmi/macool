import Charts
import MacoolCore
import SwiftUI

struct CurveEditorView: View {
    @ObservedObject var appState: AppState
    @State private var showAdvancedCurveParams = false

    private struct CurvePlotSample: Identifiable {
        let id: String
        let tempC: Double
        let levelY: Double
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerAndPresetsCard
                cleanCurvePreviewCard
                stageTriggerTableCard
                advancedCurveParamsCard
            }
            .padding(22)
        }
    }

    // MARK: - Header + 3 Invariant-Size SelectableOptionCards + Right-Aligned Auto-Diablo Switch

    private var headerAndPresetsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("温控曲线")
                            .font(.system(size: 22, weight: .bold))
                        if appState.curveConfig.preset == .custom {
                            Text("已自定义")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .liquidGlassCapsule(tint: Color.indigo.opacity(0.22))
                        }
                    }
                    Text("设置电脑到达不同温度时，散热器自动切换的档位。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    appState.resetCurveToBalanced()
                } label: {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                }
                .liquidGlassButton()
            }

            // 3 Equal-Height Sliding Liquid Glass Option Cards (Smooth Spring Slide + Liquid Bloom)
            SelectableOptionCardRow(
                items: [CurvePreset.quiet, .balanced, .performance].map { preset in
                    .init(
                        preset,
                        title: AppState.friendlyPresetName(preset),
                        subtitle: AppState.friendlyPresetSubtitle(preset),
                        icon: presetIcon(preset)
                    )
                },
                selection: appState.curveConfig.preset == .custom ? nil : appState.curveConfig.preset,
                accent: .cyan,
                spacing: 12,
                minHeight: 76
            ) { preset in
                appState.applyCurvePreset(preset)
            }

            Divider()

            // Strictly Right-Aligned Liquid Glass Switch (via LiquidGlassSwitchStyle built-in Spacer)
            Toggle(
                isOn: Binding(
                    get: { appState.curveConfig.allowDiablo },
                    set: { enabled in
                        var updated = appState.curveConfig
                        updated.allowDiablo = enabled
                        appState.curveConfig = updated
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许自动开启 37W 破坏神超频")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(
                        appState.bleManager.telemetry.supportsDiabloByPD
                            ? "高负载高温时自动冲刺 37W，需配合 45W 及以上独立充电头"
                            : "当前供电功率不足，请使用 ≥45W 独立充电头以启用超频"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(appState.bleManager.telemetry.supportsDiabloByPD ? Color.secondary : Color.orange)
                }
            }
            .liquidGlassSwitch(tint: .red)
        }
        .padding(20)
        .surfaceCard(cornerRadius: 20)
    }

    private func presetIcon(_ preset: CurvePreset) -> String {
        switch preset {
        case .quiet: return "speaker.wave.1.fill"
        case .balanced: return "scale.3d"
        case .performance: return "hare.fill"
        case .custom: return "slider.horizontal.3"
        }
    }

    // MARK: - Clean Single-Vertex `.stepEnd` Swift Charts Preview (Zero Sawtooth Overflow!)

    private var cleanCurvePreviewCard: some View {
        let cfg = appState.curveConfig
        let currentTemp = appState.latestThermal?.activeMetricEmaC ?? 45.0
        let activeY = stageToY(appState.latestOutput?.stage ?? .off, config: cfg)
        let samples = buildSingleVertexStepSamples(config: cfg)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("档位响应曲线")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("当前 Mac \(Int(currentTemp.rounded()))°C · \(appState.friendlyStageName(appState.latestOutput?.stage ?? .off))")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Chart {
                ForEach(samples) { pt in
                    AreaMark(
                        x: .value("Mac 温度", pt.tempC),
                        y: .value("档位", pt.levelY)
                    )
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.cyan.opacity(0.24), Color.blue.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Mac 温度", pt.tempC),
                        y: .value("档位", pt.levelY)
                    )
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(Color.cyan)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                }

                ForEach(cfg.points) { point in
                    if !point.isDiablo || cfg.allowDiablo {
                        let yVal = pointToY(point)
                        PointMark(
                            x: .value("触发温度", point.triggerTempC),
                            y: .value("档位", yVal)
                        )
                        .foregroundStyle(point.isDiablo ? Color.red : Color.cyan)
                        .symbolSize(44)
                    }
                }

                // Live glowing operating point for the user's Mac
                PointMark(
                    x: .value("当前 Mac 温度", min(max(currentTemp, 35), 100)),
                    y: .value("当前档位", activeY)
                )
                .foregroundStyle(Color.red.opacity(0.24))
                .symbolSize(240)

                PointMark(
                    x: .value("当前 Mac 温度", min(max(currentTemp, 35), 100)),
                    y: .value("当前档位", activeY)
                )
                .foregroundStyle(Color.red)
                .symbolSize(74)
            }
            .chartXScale(domain: 35...100)
            .chartYScale(domain: 0...10.6)
            .chartXAxis {
                AxisMarks(values: [40, 50, 60, 70, 80, 90, 100]) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel {
                        if let t = val.as(Double.self) {
                            Text("\(Int(t))°C")
                                .font(.system(size: 11))
                                .monospacedDigit()
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(values: [0, 1, 2, 3, 4, 5, 7, 9, 10]) { val in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel {
                        if let y = val.as(Double.self) {
                            Text(yAxisLabel(for: y))
                                .font(.system(size: 11))
                        }
                    }
                }
            }
            .clipped()
            .frame(height: 220)
        }
        .padding(20)
        .surfaceCard(cornerRadius: 20)
    }

    /// Single unique X vertex per stage paired with `.interpolationMethod(.stepEnd)` so AreaMark stays cleanly bounded.
    private func buildSingleVertexStepSamples(config: ThermalCurveConfig) -> [CurvePlotSample] {
        let baseY: Double = (appState.idleBehavior == .fullStop) ? 0.0 : 1.0
        var result: [CurvePlotSample] = [
            CurvePlotSample(id: "start", tempC: 35, levelY: baseY)
        ]
        var lastY = baseY
        for point in config.points {
            if point.isDiablo && !config.allowDiablo { continue }
            let x = min(max(point.triggerTempC, 35), 100)
            let y = pointToY(point)
            if let last = result.last, abs(last.tempC - x) < 0.01 {
                result[result.count - 1] = CurvePlotSample(id: "\(point.id)", tempC: x, levelY: y)
            } else {
                result.append(CurvePlotSample(id: "\(point.id)", tempC: x, levelY: y))
            }
            lastY = y
        }
        if let last = result.last, last.tempC < 100 {
            result.append(CurvePlotSample(id: "end", tempC: 100, levelY: lastY))
        }
        return result
    }

    private func pointToY(_ point: ThermalCurvePoint) -> Double {
        if point.isDiablo { return 10.0 }
        // Maps gear 0..8 -> y 1..9 so y=0 is reserved cleanly for idle/breeze baseline
        return Double(min(max(point.gear, 0), 8) + 1)
    }

    private func stageToY(_ stage: CoolingStage, config: ThermalCurveConfig) -> Double {
        switch stage {
        case .off, .breezeWarmup:
            return 0
        case .turboDiablo:
            return 10
        case .firmwareAI:
            return 4
        default:
            let g = config.point(for: stage)?.gear ?? stage.gearNumber ?? 0
            return Double(min(max(g, 0), 8) + 1)
        }
    }

    private func yAxisLabel(for value: Double) -> String {
        switch Int(value.rounded()) {
        case 0:
            return appState.idleBehavior == .fullStop ? "停机" : "柔风"
        case 1:
            return "0档"
        case 10:
            return "37W"
        default:
            return "\(Int(value.rounded()) - 1)档"
        }
    }

    // MARK: - Roomy Per-Stage Trigger Rows

    private var stageTriggerTableCard: some View {
        let cfg = appState.curveConfig

        return VStack(alignment: .leading, spacing: 12) {
            Text("各档位启动温度")
                .font(.system(size: 14, weight: .semibold))

            VStack(spacing: 8) {
                ForEach(cfg.points) { point in
                    let isDiablo = point.isDiablo
                    let disabled = isDiablo && !cfg.allowDiablo
                    let gearModel = CoolerGear.clamped(gearNumber: point.gear)

                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(isDiablo ? (cfg.allowDiablo ? Color.red : Color.secondary) : Color.cyan)
                                .frame(width: 8, height: 8)
                            Text(isDiablo ? "破坏神 · 37W" : "\(gearModel.rawValue) 档 · \(gearModel.nominalWatts)W")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                        }
                        .frame(width: 124, alignment: .leading)

                        LiquidGlassSlider(
                            value: Binding(
                                get: { point.triggerTempC },
                                set: { appState.updateCurvePoint(stage: point.stage, triggerTempC: $0.rounded()) }
                            ),
                            in: 35...100,
                            step: 1,
                            tint: isDiablo ? .red : .blue
                        )
                        .disabled(disabled)

                        Text("\(Int(point.triggerTempC.rounded()))°C")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(disabled ? Color.secondary : (isDiablo ? Color.red : Color.cyan))
                            .frame(width: 48, alignment: .trailing)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .insetSurface(cornerRadius: 12)
                    .opacity(disabled ? 0.5 : 1.0)
                }
            }
        }
        .padding(20)
        .surfaceCard(cornerRadius: 20)
    }

    // MARK: - Collapsed Advanced Control Parameters

    private var advancedCurveParamsCard: some View {
        DisclosureGroup(isExpanded: $showAdvancedCurveParams) {
            VStack(alignment: .leading, spacing: 16) {
                Divider()
                    .padding(.top, 8)

                VStack(alignment: .leading, spacing: 8) {
                    Text("参考温度来源")
                        .font(.system(size: 13, weight: .medium))

                    LiquidGlassSegmentedControl(
                        items: ThermalMetricMode.allCases.map {
                            .init($0, title: friendlyMetricLabel($0))
                        },
                        selection: Binding(
                            get: { appState.curveConfig.metricMode },
                            set: { newMode in
                                var updated = appState.curveConfig
                                updated.metricMode = newMode
                                appState.curveConfig = updated
                            }
                        ),
                        tint: .cyan,
                        height: 32
                    )
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 18),
                        GridItem(.flexible(), spacing: 18),
                    ],
                    spacing: 14
                ) {
                    advancedSlider(
                        title: "降档滞回温差",
                        valueText: String(format: "%.1f°C", appState.curveConfig.hysteresisC),
                        subtitle: "避免温度在临界点上下反复切档",
                        value: Binding(
                            get: { appState.curveConfig.hysteresisC },
                            set: { var c = appState.curveConfig; c.hysteresisC = $0; appState.curveConfig = c }
                        ),
                        range: 2...12,
                        step: 0.5
                    )

                    advancedSlider(
                        title: "切档最短保持时间",
                        valueText: "\(Int(appState.curveConfig.minimumDwellSeconds)) 秒",
                        subtitle: "每次换档后稳定运行的最短时长",
                        value: Binding(
                            get: { appState.curveConfig.minimumDwellSeconds },
                            set: { var c = appState.curveConfig; c.minimumDwellSeconds = $0; appState.curveConfig = c }
                        ),
                        range: 5...120,
                        step: 5
                    )

                    advancedSlider(
                        title: "升档确认等待",
                        valueText: "\(Int(appState.curveConfig.stepUpDebounceSeconds)) 秒",
                        subtitle: "忽略短暂瞬间升温尖峰",
                        value: Binding(
                            get: { appState.curveConfig.stepUpDebounceSeconds },
                            set: { var c = appState.curveConfig; c.stepUpDebounceSeconds = $0; appState.curveConfig = c }
                        ),
                        range: 0...30,
                        step: 1
                    )

                    advancedSlider(
                        title: "降档确认等待",
                        valueText: "\(Int(appState.curveConfig.stepDownDebounceSeconds)) 秒",
                        subtitle: "确认温度稳定回落后再降档",
                        value: Binding(
                            get: { appState.curveConfig.stepDownDebounceSeconds },
                            set: { var c = appState.curveConfig; c.stepDownDebounceSeconds = $0; appState.curveConfig = c }
                        ),
                        range: 0...60,
                        step: 2
                    )

                    advancedSlider(
                        title: "停机前余热吹散",
                        valueText: "\(Int(appState.curveConfig.soakBackSeconds)) 秒",
                        subtitle: "高负载结束时先以低档散去机身余热",
                        value: Binding(
                            get: { appState.curveConfig.soakBackSeconds },
                            set: { var c = appState.curveConfig; c.soakBackSeconds = $0; appState.curveConfig = c }
                        ),
                        range: 0...60,
                        step: 5
                    )

                    advancedSlider(
                        title: "温度平滑响应",
                        valueText: String(format: "%.2f", appState.curveConfig.emaAlpha),
                        subtitle: "数值越小越平顺，越大反应越灵敏",
                        value: Binding(
                            get: { appState.curveConfig.emaAlpha },
                            set: { var c = appState.curveConfig; c.emaAlpha = $0; appState.curveConfig = c }
                        ),
                        range: 0.05...0.50,
                        step: 0.01
                    )
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.2")
                    .foregroundStyle(.secondary)
                Text("高级控温参数")
                    .font(.system(size: 13.5, weight: .semibold))
            }
        }
        .padding(18)
        .surfaceCard(cornerRadius: 20)
    }

    private func friendlyMetricLabel(_ mode: ThermalMetricMode) -> String {
        switch mode {
        case .composite: return "综合温度"
        case .cpuPeak: return "CPU 峰值"
        case .gpuPeak: return "GPU 峰值"
        case .maxCpuGpu: return "CPU/GPU 最高"
        }
    }

    private func advancedSlider(
        title: String,
        valueText: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
            }
            LiquidGlassSlider(value: value, in: range, step: step, tint: .cyan, compact: true)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}
