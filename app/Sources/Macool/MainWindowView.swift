import MacoolCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var appState: AppState
    @State private var renamingDevice: SavedCoolerDevice?
    @State private var renameDraft: String = ""

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 224, ideal: 244, max: 270)
        } detail: {
            ZStack {
                AmbientLiquidBackdrop(
                    mood: appState.ambientMood,
                    customAccent: appState.activeRGBDisplayColor
                )

                detailView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 660)
        .onAppear {
            appState.notifyDiagnosticsTabActive(appState.selectedTab == .diagnostics)
        }
        .onChange(of: appState.selectedTab) { _, newTab in
            appState.notifyDiagnosticsTabActive(newTab == .diagnostics)
        }
        .onDisappear {
            appState.notifyDiagnosticsTabActive(false)
        }
        .sheet(isPresented: $appState.showAddCoolerSheet) {
            AddCoolerSheet(appState: appState)
        }
        .alert(
            "重命名散热器",
            isPresented: Binding(
                get: { renamingDevice != nil },
                set: { if !$0 { renamingDevice = nil } }
            )
        ) {
            TextField("设备名称", text: $renameDraft)
            Button("取消", role: .cancel) { renamingDevice = nil }
            Button("保存") {
                if let target = renamingDevice {
                    appState.renameDevice(id: target.id, newName: renameDraft)
                }
                renamingDevice = nil
            }
        } message: {
            Text("为这台散热器设置一个便于识别的自定义名称。")
        }
    }

    // MARK: - Clean Apple Sidebar

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            List {
                Section("我的设备") {
                    if appState.savedDevices.isEmpty {
                        defaultUnpairedDeviceRow
                    } else {
                        ForEach(appState.savedDevices) { device in
                            savedDeviceRow(device)
                        }
                    }

                    Button {
                        appState.showAddCoolerSheet = true
                    } label: {
                        Label("添加散热器", systemImage: "plus.circle.fill")
                            .font(.system(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .padding(.vertical, 4)
                }

                Section {
                    ForEach(MainNavigationTab.primaryTabs) { tab in
                        sidebarTabRow(tab)
                    }
                }
            }
            .listStyle(.sidebar)

            VStack(spacing: 8) {
                // Discreet footer link for Engineering Diagnostics
                Button {
                    appState.selectedTab = .diagnostics
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: MainNavigationTab.diagnostics.systemImage)
                            .font(.system(size: 12))
                        Text(MainNavigationTab.diagnostics.displayName)
                            .font(.system(size: 12.5, weight: appState.selectedTab == .diagnostics ? .semibold : .regular))
                        Spacer()
                    }
                    .foregroundStyle(appState.selectedTab == .diagnostics ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background {
                        if appState.selectedTab == .diagnostics {
                            Capsule(style: .continuous)
                                .fill(Color.accentColor.opacity(0.13))
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)

                sidebarConnectionPill
            }
            .padding(12)
        }
    }

    private func sidebarTabRow(_ tab: MainNavigationTab) -> some View {
        let selected = appState.selectedTab == tab
        return Button {
            appState.selectedTab = tab
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 20)
                Text(tab.displayName)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                Spacer()
                if tab == .safety,
                   appState.antiCondensationEnabled,
                   let zone = appState.latestOutput?.dewPointEvaluation.zone,
                   zone == .trip || zone == .cooldownLockout
                {
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
    }

    private var defaultUnpairedDeviceRow: some View {
        HStack(spacing: 10) {
            deviceThumbnail(model: appState.activeDeviceModel, colorway: appState.activeColorway)
            VStack(alignment: .leading, spacing: 2) {
                Text(appState.activeDeviceTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle()
                        .fill(connectionDotColor)
                        .frame(width: 6, height: 6)
                    Text(appState.bleManager.connectionState.displayTitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                if let versionLine = AppState.formattedVersionLine(
                    fw: appState.displayFirmwareVersion,
                    hw: appState.displayHardwareVersion
                ) {
                    Text(versionLine)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
            if appState.bleManager.connectionState.isConnected,
               let watts = appState.bleManager.telemetry.watts
            {
                Text("\(watts)W")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.selectedTab = .overview
        }
        .contextMenu {
            if appState.activeDeviceModel.supportsColorwaySelection {
                let targetColorway: CoolerColorway = (appState.activeColorway == .carbonBlack) ? .frostWhite : .carbonBlack
                Button(targetColorway == .frostWhite ? "切换为霜月白" : "切换为暗夜黑") {
                    appState.setActiveColorway(targetColorway)
                }
            }
        }
    }

    private func savedDeviceRow(_ device: SavedCoolerDevice) -> some View {
        let isActive = (appState.bleManager.activePeripheralID == device.id)
        let isConnected = isActive && appState.bleManager.connectionState.isConnected
        let versionLine = AppState.formattedVersionLine(
            fw: appState.displayFirmwareVersion(for: device),
            hw: appState.displayHardwareVersion(for: device)
        )

        return HStack(spacing: 10) {
            deviceThumbnail(model: device.model, colorway: device.colorway)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(device.customName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if isConnected {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                    }
                }

                if isConnected {
                    let plate = appState.bleManager.telemetry.coldPlateC.map { "\($0)°C" } ?? "--°C"
                    let watts = appState.bleManager.telemetry.watts.map { "\($0)W" } ?? "--W"
                    Text("\(plate) · \(watts)")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text(isActive ? appState.bleManager.connectionState.displayTitle : "轻点连接")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let versionLine {
                    Text(versionLine)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 0)

            if isActive && !isConnected && !appState.bleManager.isYieldedToPhone {
                ProgressView()
                    .controlSize(.mini)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            appState.selectedTab = .overview
            if !isConnected {
                appState.selectDevice(device)
            }
        }
        .contextMenu {
            Button("连接此设备") {
                appState.selectDevice(device)
            }
            if isConnected {
                Button("断开连接") {
                    appState.bleManager.disconnectCurrentDevice()
                }
            }
            if device.model.supportsColorwaySelection {
                let targetColorway: CoolerColorway = (device.colorway == .carbonBlack) ? .frostWhite : .carbonBlack
                Button(targetColorway == .frostWhite ? "切换为霜月白" : "切换为暗夜黑") {
                    appState.setDeviceColorway(id: device.id, colorway: targetColorway)
                }
            }
            Button("重命名…") {
                renameDraft = device.customName
                renamingDevice = device
            }
            Divider()
            Button("移除设备", role: .destructive) {
                appState.removeDevice(id: device.id)
            }
        }
    }

    private func deviceThumbnail(model: CoolerModelDescriptor, colorway: CoolerColorway) -> some View {
        CoolerArtworkView(
            model: model,
            colorway: colorway,
            accentColor: appState.activeRGBDisplayColor ?? .cyan,
            isLit: appState.isRGBEnabled,
            isDiablo: appState.isDiabloActive,
            size: 32
        )
        .frame(width: 30, height: 32)
    }

    private var sidebarConnectionPill: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(connectionDotColor)
                    .frame(width: 8, height: 8)
                Text(appState.bleManager.connectionState.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Button {
                    appState.bleManager.reconnectNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .surfaceCapsuleButton(height: 26, isCircle: true)
                .help("重新连接")
            }

            if appState.bleManager.isYieldedToPhone {
                Button {
                    appState.bleManager.resumeFromYield()
                } label: {
                    Label("恢复 Mac 控制", systemImage: "laptopcomputer")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
                .liquidGlassButton(prominent: true, tint: .blue, shape: .capsule)
            } else {
                Button {
                    appState.bleManager.yieldToPhone()
                } label: {
                    Label("让出给手机", systemImage: "iphone.radiowaves.left.and.right")
                }
                .surfaceCapsuleButton(height: 30, fullWidth: true)
                .help("暂时断开蓝牙，供手机 App 接管或升级固件")
            }
        }
        .padding(12)
        .surfaceCard(cornerRadius: 16)
    }

    private var connectionDotColor: Color {
        switch appState.bleManager.connectionState {
        case .ready: return .green
        case .scanning, .connecting, .discovering: return .blue
        case .yieldedToPhone: return .orange
        case .bluetoothUnavailable: return .red
        case .disconnected, .sleeping: return .secondary
        }
    }

    // MARK: - Detail Router

    @ViewBuilder
    private var detailView: some View {
        switch appState.selectedTab {
        case .overview:
            DeviceOverviewView(appState: appState)
        case .curve:
            CurveEditorView(appState: appState)
        case .safety:
            SafetyCenterView(appState: appState)
        case .diagnostics:
            DiagnosticsView(appState: appState)
        }
    }
}
