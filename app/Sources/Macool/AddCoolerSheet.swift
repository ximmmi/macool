import MacoolCore
import SwiftUI

struct AddCoolerSheet: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var customNamesByID: [UUID: String] = [:]

    var body: some View {
        ZStack {
            AmbientLiquidBackdrop(mood: .idle, customAccent: .cyan)

            VStack(spacing: 0) {
                headerBanner
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 14)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        radarScanSection
                        supportedModelMatrixSection
                    }
                    .padding(22)
                }
            }
        }
        .frame(width: 650, height: 670)
        .onAppear {
            appState.bleManager.startDiscoveryScan()
        }
        .onDisappear {
            appState.bleManager.stopDiscoveryScan()
        }
    }

    // MARK: - Header

    private var headerBanner: some View {
        HStack(spacing: 16) {
            CoolerArtworkView(
                model: .redMagic8Pro,
                colorway: appState.activeColorway,
                accentColor: .cyan,
                isLit: true,
                size: 64
            )
            .frame(width: 60, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text("添加散热器")
                    .font(.system(size: 20, weight: .bold))
                Text("将散热器靠近 Mac 并接通独立电源，Macool 正在自动搜索附近的兼容散热器。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button("完成") {
                dismiss()
            }
            .liquidGlassButton()
        }
    }

    // MARK: - Live BLE Radar Scan Section

    private var radarScanSection: some View {
        let discovered = appState.bleManager.discoveredCoolers
        let isScanning = appState.bleManager.isDiscoveryScanning
        let alreadyConnected = appState.bleManager.connectionState.isConnected

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 8) {
                    if isScanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .foregroundStyle(.blue)
                    }
                    Text(isScanning ? "正在搜索附近散热器…" : "附近的散热器")
                        .font(.system(size: 14, weight: .semibold))
                }

                Spacer()

                Button {
                    appState.bleManager.startDiscoveryScan()
                } label: {
                    Label("重新搜索", systemImage: "arrow.clockwise")
                }
                .surfaceCapsuleButton(height: 28, horizontalPadding: 12)
            }

            if discovered.isEmpty {
                VStack(spacing: 10) {
                    RadarPulseGraphic(isScanning: isScanning)
                        .frame(width: 64, height: 64)

                    Text(alreadyConnected ? "正在搜索更多可添加的散热器" : "暂未发现可连接的散热器")
                        .font(.system(size: 13.5, weight: .semibold))

                    Text(
                        alreadyConnected
                            ? "当前已连接 1 台散热器；已连接设备不会重复广播，如需添加新设备请将其通电靠近。"
                            : "请确认散热器已接通独立充电头，且手机端配套 App 已断开蓝牙连接。"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .surfaceCard(cornerRadius: 16)
            } else {
                VStack(spacing: 10) {
                    ForEach(discovered) { cooler in
                        discoveredCoolerRow(cooler)
                    }
                }
            }
        }
    }

    private func discoveredCoolerRow(_ cooler: DiscoveredCooler) -> some View {
        let nameBinding = Binding<String>(
            get: { customNamesByID[cooler.id] ?? cooler.model.displayName },
            set: { customNamesByID[cooler.id] = $0 }
        )

        return HStack(spacing: 14) {
            CoolerArtworkView(
                model: cooler.model,
                colorway: appState.activeColorway,
                accentColor: cooler.model.isSupported ? .cyan : .secondary,
                isLit: cooler.model.isSupported,
                showModelBadge: true,
                size: 52
            )
            .frame(width: 50, height: 52)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(cooler.model.displayName)
                        .font(.system(size: 14, weight: .bold))
                    if cooler.model.isSupported {
                        Text("已支持")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.green)
                    } else {
                        Text("即将支持")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 10) {
                    rssiIndicator(rssi: cooler.rssi)
                    if let snap = cooler.passiveSnapshot {
                        if let temp = snap.coldPlateTempC {
                            Text("冷板 \(temp)°C")
                        }
                        if let on = snap.isPowerOn {
                            Text(on ? "运行中" : "已停机")
                        }
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

                if cooler.model.isSupported {
                    TextField("自定义名称（例如：桌面散热器）", text: nameBinding)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(maxWidth: 260)
                }
            }

            Spacer(minLength: 8)

            if cooler.model.isSupported {
                Button("连接并添加") {
                    appState.addAndConnect(
                        discovered: cooler,
                        customName: nameBinding.wrappedValue
                    )
                    dismiss()
                }
                .liquidGlassButton(prominent: true, tint: .blue)
            } else {
                Text("即将支持")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .insetSurface(cornerRadius: 10)
            }
        }
        .padding(14)
        .surfaceCard(cornerRadius: 16, tint: cooler.model.isSupported ? .blue : nil)
    }

    private func rssiIndicator(rssi: Int) -> some View {
        let level: (bars: Int, label: String, color: Color) = {
            if rssi >= -55 { return (4, "信号极佳", .green) }
            if rssi >= -68 { return (3, "信号良好", .green) }
            if rssi >= -80 { return (2, "信号一般", .orange) }
            return (1, "信号较弱", .red)
        }()
        return HStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(1...4, id: \.self) { bar in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(bar <= level.bars ? level.color : Color.secondary.opacity(0.25))
                        .frame(width: 3, height: CGFloat(bar * 3 + 2))
                }
            }
            Text("\(level.label) (\(rssi) dBm)")
                .monospacedDigit()
        }
    }

    // MARK: - Supported Model Matrix (All 5 Cards Framed Cleanly!)

    private var supportedModelMatrixSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("兼容的散热器型号")
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10),
                ],
                spacing: 10
            ) {
                ForEach(CoolerModelDescriptor.catalog) { model in
                    modelCatalogCard(model)
                }
            }
        }
    }

    private func modelCatalogCard(_ model: CoolerModelDescriptor) -> some View {
        HStack(spacing: 12) {
            CoolerArtworkView(
                model: model,
                colorway: model.supportsColorwaySelection ? appState.activeColorway : .carbonBlack,
                accentColor: model.isSupported ? .cyan : .secondary,
                isLit: model.isSupported,
                showModelBadge: true,
                size: 48
            )
            .frame(width: 46, height: 48)
            .opacity(model.isSupported ? 1.0 : 0.65)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                Text("峰值 \(model.maxWatts)W")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if model.isSupported {
                    Text("已支持")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                } else {
                    Text("即将支持")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(11)
        .surfaceCard(cornerRadius: 15, tint: model.isSupported ? .green : nil)
    }
}

private struct RadarPulseGraphic: View {
    let isScanning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isScanning)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.0) / 2.0
            ZStack {
                if isScanning {
                    Circle()
                        .stroke(Color.cyan.opacity(1.0 - phase), lineWidth: 2)
                        .scaleEffect(0.35 + phase * 0.75)

                    Circle()
                        .stroke(Color.blue.opacity(1.0 - ((phase + 0.5).truncatingRemainder(dividingBy: 1.0))), lineWidth: 1.5)
                        .scaleEffect(0.35 + ((phase + 0.5).truncatingRemainder(dividingBy: 1.0)) * 0.75)
                }

                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.cyan)
                    .frame(width: 40, height: 40)
                    .liquidGlassCircle(tint: .cyan.opacity(0.25))
            }
        }
    }
}
