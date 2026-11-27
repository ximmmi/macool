import AppKit
import Combine
import Foundation
import MacoolCore
import OSLog
import ServiceManagement
import SwiftUI

// MARK: - Navigation & Consumer-Friendly Enums

enum MainNavigationTab: String, CaseIterable, Identifiable {
    case overview = "overview"
    case curve = "curve"
    case safety = "safety"
    case diagnostics = "diagnostics"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .overview: return "控制"
        case .curve: return "温控曲线"
        case .safety: return "安全与设置"
        case .diagnostics: return "硬件诊断"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "slider.horizontal.3"
        case .curve: return "chart.xyaxis.line"
        case .safety: return "shield.checkered"
        case .diagnostics: return "wrench.and.screwdriver"
        }
    }

    static var primaryTabs: [MainNavigationTab] {
        [.overview, .curve, .safety]
    }
}

/// Active cooling strategy when the Master Power Switch is ON (cleanly separated from Power OFF!).
public enum ActiveControlStyle: String, CaseIterable, Identifiable {
    case auto = "auto"
    case manual = "manual"
    case firmwareAI = "firmwareAI"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "智能联动"
        case .manual: return "手动控档"
        case .firmwareAI: return "固件 AI"
        }
    }

    public var compactName: String {
        switch self {
        case .auto: return "智能"
        case .manual: return "手动"
        case .firmwareAI: return "AI"
        }
    }

    public var subtitle: String {
        switch self {
        case .auto: return "跟随电脑温度自动调档"
        case .manual: return "自由固定 0–8 档或 37W 超频"
        case .firmwareAI: return "散热器内置约 15–16°C 冷板恒温"
        }
    }
}

/// Effortless 3-tier anti-condensation strength presets for everyday users.
public enum ProtectionStrength: String, CaseIterable, Identifiable {
    case cool = "cool"
    case standard = "standard"
    case humid = "humid"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cool: return "强劲制冷"
        case .standard: return "标准推荐"
        case .humid: return "强效防潮"
        }
    }

    public var floorTempC: Double {
        switch self {
        case .cool: return 18.0
        case .standard: return 21.0
        case .humid: return 24.0
        }
    }

    public var subtitle: String {
        switch self {
        case .cool: return "干燥环境，降温更激进"
        case .standard: return "四季通用，平衡降温与防潮"
        case .humid: return "阴雨 / 梅雨 / 高湿环境"
        }
    }
}

public enum HumidityPresetKind: String, CaseIterable, Identifiable {
    case conservative21 = "conservative21"
    case dry = "dry"
    case airConditioned = "airConditioned"
    case humidRainy = "humidRainy"
    case monsoon = "monsoon"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .conservative21: return "标准安全 (21°C)"
        case .dry: return "干燥 (22°C / 40%)"
        case .airConditioned: return "空调房 (25°C / 55%)"
        case .humidRainy: return "阴雨 (26°C / 75%)"
        case .monsoon: return "梅雨高湿 (28°C / 85%)"
        case .custom: return "自定义温湿度"
        }
    }
}

public enum RGBPresetKind: String, CaseIterable, Identifiable {
    case off = "off"
    case rainbow = "rainbow"
    case colorBreath = "colorBreath"
    case monoBreath = "monoBreath"
    case solid = "solid"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关灯"
        case .rainbow: return "炫彩"
        case .colorBreath: return "炫彩呼吸"
        case .monoBreath: return "单色呼吸"
        case .solid: return "常亮"
        }
    }

    public var usesCustomColor: Bool {
        self == .monoBreath || self == .solid
    }

    public static var litModes: [RGBPresetKind] {
        [.rainbow, .colorBreath, .monoBreath, .solid]
    }
}

/// Visual presentation mode for the main overview hero stage.
public enum HeroVisualMode: String, CaseIterable, Identifiable {
    case interactive3D = "interactive3D"
    case compact2D = "compact2D"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .interactive3D: return "3D 互动"
        case .compact2D: return "2D 精简"
        }
    }

    public var compactName: String {
        switch self {
        case .interactive3D: return "3D"
        case .compact2D: return "2D"
        }
    }
}

/// Rolling telemetry sample for live Swift Charts trend graphs.
struct TelemetryHistoryPoint: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let macTempC: Double
    let plateTempC: Double?
    let floorTempC: Double
    let watts: Int?
    let rpm: Int?
}

// MARK: - Minimal Menu Bar Icon Model

/// Minimal observable model for `MenuBarExtra` so `MacoolApp.body` only recomputes
/// when the menu bar SF Symbol name actually changes (~0–2×/hour).
@MainActor
final class MenuBarStatusModel: ObservableObject {
    @Published var symbolName: String = "snowflake"
}

// MARK: - AppState

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    private static let persistenceLogger = Logger(subsystem: "io.github.ximmmi.macool", category: "persistence")

    // MARK: Persistence Keys

    private enum Keys {
        static let isPowerEnabled = "macool.v3.isPowerEnabled"
        static let activeControlStyle = "macool.v3.activeControlStyle"
        static let idleBehavior = "macool.v6.idleBehavior"
        static let manualGear = "macool.manualGear"
        static let manualDiablo = "macool.manualDiablo"
        static let antiCondensationEnabled = "macool.v3.antiCondensationEnabled"
        static let simpleFloorTempC = "macool.v3.simpleFloorTempC"
        static let useAmbientDewPointMode = "macool.v3.useAmbientDewPointMode"
        static let presetKind = "macool.humidityPresetKind"
        static let customAmbientC = "macool.customAmbientC"
        static let customHumidity = "macool.customHumidityPercent"
        static let autoTurnOffOnSleep = "macool.v3.autoTurnOffOnSleep"
        static let turnOffOnQuit = "macool.turnOffOnQuit"
        static let hasRGBPreference = "macool.hasRGBPreference"
        static let rgbModeKind = "macool.rgbModeKind"
        static let lastLitRGBModeKind = "macool.v3.lastLitRGBModeKind"
        static let rgbR = "macool.rgbR"
        static let rgbG = "macool.rgbG"
        static let rgbB = "macool.rgbB"
        static let curveConfigJSON = "macool.curveConfig.v2"
        static let dewPointConfigJSON = "macool.dewPointConfig.v2"
        static let savedDevicesJSON = "macool.savedDevices.v2"
        static let heroVisualMode = "macool.v7.heroVisualMode"
        static let lowPower3DVisuals = "macool.v7.lowPower3DVisuals"
        static let defaultColorway = "macool.v7.defaultColorway"
    }

    private static let maxHistorySamples = 150 // 5 minutes at 2s intervals

    // MARK: Core Modules & Lifecycle Bridges

    let bleManager: CoolerBLEManager
    let menuBarStatus = MenuBarStatusModel()
    var openMainWindowHandler: (() -> Void)?

    private let thermalMonitor: ThermalMonitor
    private let controller: CoolingController
    private let userDefaults: UserDefaults

    func openMainWindow() {
        openMainWindowHandler?()
    }

    // MARK: Navigation & Modal State

    @Published var selectedTab: MainNavigationTab = .overview
    @Published var showAddCoolerSheet: Bool = false

    // MARK: Published Runtime State

    @Published private(set) var latestThermal: ThermalSnapshot?
    @Published private(set) var latestOutput: ControllerOutput?
    @Published private(set) var telemetryHistory: [TelemetryHistoryPoint] = []
    @Published private(set) var savedDevices: [SavedCoolerDevice] = []
    @Published var launchAtLoginEnabled: Bool = false
    @Published var launchAtLoginError: String?
    @Published var copiedDiagnosticsNotice: Bool = false

    // MARK: Master Switches & Effortless Controls

    /// Master Cooling Power Switch (ON = follow activeControlStyle; OFF = stop cooling 0x1011=0x03).
    @Published var isPowerEnabled: Bool {
        didSet {
            userDefaults.set(isPowerEnabled, forKey: Keys.isPowerEnabled)
            syncControllerModeAndTick()
            recomputeControlLoopSchedule()
        }
    }

    /// Active strategy when power is ON: 智能联动 vs 手动控档 vs 固件 AI.
    @Published var activeControlStyle: ActiveControlStyle {
        didSet {
            userDefaults.set(activeControlStyle.rawValue, forKey: Keys.activeControlStyle)
            if isPowerEnabled {
                syncControllerModeAndTick()
            }
            recomputeControlLoopSchedule()
        }
    }

    /// Idle / low-temp keep-alive behavior when Power Switch is ON (default: .keepAlive4W).
    @Published var idleBehavior: IdleBehavior {
        didSet {
            userDefaults.set(idleBehavior.rawValue, forKey: Keys.idleBehavior)
            tickControlLoop(forceBLE: true)
        }
    }

    @Published var manualGear: Int {
        didSet {
            let clamped = min(max(manualGear, 0), 8)
            if clamped != manualGear {
                manualGear = clamped
                return
            }
            userDefaults.set(manualGear, forKey: Keys.manualGear)
            if isPowerEnabled && activeControlStyle == .manual {
                syncControllerModeAndTick()
            }
        }
    }

    @Published var manualDiablo: Bool {
        didSet {
            userDefaults.set(manualDiablo, forKey: Keys.manualDiablo)
            if isPowerEnabled && activeControlStyle == .manual {
                syncControllerModeAndTick()
            }
        }
    }

    /// Master Anti-Condensation Protection Switch (default ON).
    @Published var antiCondensationEnabled: Bool {
        didSet {
            userDefaults.set(antiCondensationEnabled, forKey: Keys.antiCondensationEnabled)
            syncControllerModeAndTick()
            syncMenuBarSymbol()
            recomputeControlLoopSchedule()
        }
    }

    /// Simple cold-plate minimum temperature slider (-5°C–35°C, default 21°C).
    @Published var simpleFloorTempC: Double {
        didSet {
            let clamped = min(max(simpleFloorTempC, -5.0), 35.0)
            if abs(clamped - simpleFloorTempC) > 0.001 {
                simpleFloorTempC = clamped
                return
            }
            userDefaults.set(simpleFloorTempC, forKey: Keys.simpleFloorTempC)
            if !useAmbientDewPointMode {
                tickControlLoop()
            }
        }
    }

    /// Advanced option: compute floor automatically from room temp + humidity instead of the simple floor slider.
    @Published var useAmbientDewPointMode: Bool {
        didSet {
            userDefaults.set(useAmbientDewPointMode, forKey: Keys.useAmbientDewPointMode)
            tickControlLoop()
        }
    }

    @Published var selectedPresetKind: HumidityPresetKind {
        didSet {
            userDefaults.set(selectedPresetKind.rawValue, forKey: Keys.presetKind)
            if useAmbientDewPointMode {
                tickControlLoop()
            }
        }
    }

    @Published var customAmbientC: Double {
        didSet {
            userDefaults.set(customAmbientC, forKey: Keys.customAmbientC)
            if useAmbientDewPointMode && selectedPresetKind == .custom {
                tickControlLoop()
            }
        }
    }

    @Published var customHumidityPercent: Double {
        didSet {
            userDefaults.set(customHumidityPercent, forKey: Keys.customHumidity)
            if useAmbientDewPointMode && selectedPresetKind == .custom {
                tickControlLoop()
            }
        }
    }

    @Published var autoTurnOffOnSleep: Bool {
        didSet {
            userDefaults.set(autoTurnOffOnSleep, forKey: Keys.autoTurnOffOnSleep)
        }
    }

    @Published var turnOffOnQuit: Bool {
        didSet {
            userDefaults.set(turnOffOnQuit, forKey: Keys.turnOffOnQuit)
        }
    }

    @Published var rgbModeKind: RGBPresetKind {
        didSet {
            if rgbModeKind != .off {
                lastLitRGBModeKind = rgbModeKind
            }
            userDefaults.set(true, forKey: Keys.hasRGBPreference)
            userDefaults.set(rgbModeKind.rawValue, forKey: Keys.rgbModeKind)
            applyRGBPreference()
        }
    }

    @Published var lastLitRGBModeKind: RGBPresetKind {
        didSet {
            if lastLitRGBModeKind != .off {
                userDefaults.set(lastLitRGBModeKind.rawValue, forKey: Keys.lastLitRGBModeKind)
            }
        }
    }

    @Published var rgbColor: Color {
        didSet {
            let comps = Self.extractRGBBytes(from: rgbColor)
            userDefaults.set(true, forKey: Keys.hasRGBPreference)
            userDefaults.set(Int(comps.r), forKey: Keys.rgbR)
            userDefaults.set(Int(comps.g), forKey: Keys.rgbG)
            userDefaults.set(Int(comps.b), forKey: Keys.rgbB)
            if rgbModeKind.usesCustomColor {
                applyRGBPreference()
            }
        }
    }

    // MARK: Appearance & Visual Display Preferences

    /// Main overview hero stage presentation mode (3D Interactive vs 2D Compact, default `.interactive3D`).
    @Published var heroVisualMode: HeroVisualMode {
        didSet {
            guard !isBootstrapping else { return }
            userDefaults.set(heroVisualMode.rawValue, forKey: Keys.heroVisualMode)
        }
    }

    /// Low-power 3D rendering mode (disables SSAO & caps frame rate to 30 FPS / 2x MSAA).
    @Published var lowPower3DVisuals: Bool {
        didSet {
            guard !isBootstrapping else { return }
            userDefaults.set(lowPower3DVisuals, forKey: Keys.lowPower3DVisuals)
        }
    }

    /// Active hardware colorway (synced per saved device & persisted as default fallback).
    @Published var activeColorway: CoolerColorway {
        didSet {
            guard !isBootstrapping else { return }
            userDefaults.set(activeColorway.rawValue, forKey: Keys.defaultColorway)
            guard !isSyncingColorwayFromDevice else { return }
            persistActiveDeviceColorway(activeColorway)
        }
    }

    // MARK: Customizable Core Configs

    @Published var curveConfig: ThermalCurveConfig {
        didSet {
            guard !isBootstrapping else { return }
            let validated = curveConfig.validated()
            if validated != curveConfig {
                curveConfig = validated
                return
            }
            persistCodable(curveConfig, forKey: Keys.curveConfigJSON)
            controller.updateCurveConfig(curveConfig)
            thermalMonitor.updateConfiguration(
                metricMode: curveConfig.metricMode,
                emaAlpha: curveConfig.emaAlpha
            )
            tickControlLoop()
        }
    }

    @Published var dewPointConfig: DewPointConfig {
        didSet {
            guard !isBootstrapping else { return }
            let validated = dewPointConfig.validated()
            if validated != dewPointConfig {
                dewPointConfig = validated
                return
            }
            persistCodable(dewPointConfig, forKey: Keys.dewPointConfigJSON)
            tickControlLoop()
        }
    }

    // MARK: Private Timers, Adaptive Loop State & Subscriptions

    private enum ControlLoopSchedule: Equatable {
        case paused
        case activeWithSMC(intervalSeconds: Double, leewayMs: Int)
        case backgroundManualSafetyOnly(intervalSeconds: Double, leewayMs: Int)
    }

    private final class AtomicBoolBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool

        init(_ initialValue: Bool) {
            self.value = initialValue
        }

        func get() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set(_ newValue: Bool) {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }

    private let controlQueue = DispatchQueue(label: "io.github.ximmmi.macool.control", qos: .utility)
    private let includeDiagnosticsKeysFlag = AtomicBoolBox(false)
    private var controlTimer: DispatchSourceTimer?
    private var currentControlSchedule: ControlLoopSchedule = .paused
    private var isMainWindowOpen: Bool = false
    private var isMenuBarPopoverOpen: Bool = false
    private var isDiagnosticsTabActive: Bool = false
    private var isSystemSleeping: Bool = false
    private var isImmediateSampleInFlight: Bool = false
    private var pendingImmediateForceBLE: Bool = false
    private var historyBuffer: [TelemetryHistoryPoint] = []
    private var cachedLatestThermal: ThermalSnapshot?
    private var cachedLatestOutput: ControllerOutput?

    private var isAnyUIVisible: Bool {
        isMainWindowOpen || isMenuBarPopoverOpen
    }

    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var copiedNoticeWorkItem: DispatchWorkItem?
    private var isBootstrapping = true
    private var isSyncingColorwayFromDevice = false
    private var selectedDeviceID: UUID?

    // MARK: Initialization

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let bleManager = CoolerBLEManager(userDefaults: userDefaults, startCentralManager: true)
        self.bleManager = bleManager

        // Calling `.validated()` cleanly migrates any saved legacy 7-point curve to include `.s0` (0档 4W)
        let loadedCurve: ThermalCurveConfig = Self.loadCodable(
            ThermalCurveConfig.self,
            from: userDefaults,
            forKey: Keys.curveConfigJSON
        )?.validated() ?? .balanced

        let loadedDewConfig: DewPointConfig = Self.loadCodable(
            DewPointConfig.self,
            from: userDefaults,
            forKey: Keys.dewPointConfigJSON
        )?.validated() ?? .default

        let loadedDevices: [SavedCoolerDevice] = Self.loadCodable(
            [SavedCoolerDevice].self,
            from: userDefaults,
            forKey: Keys.savedDevicesJSON
        ) ?? []

        self.thermalMonitor = ThermalMonitor(
            emaAlpha: loadedCurve.emaAlpha,
            metricMode: loadedCurve.metricMode
        )

        let savedPower = userDefaults.object(forKey: Keys.isPowerEnabled) != nil
            ? userDefaults.bool(forKey: Keys.isPowerEnabled)
            : true
        let savedStyle = ActiveControlStyle(rawValue: userDefaults.string(forKey: Keys.activeControlStyle) ?? "") ?? .auto
        let savedIdleBehavior = IdleBehavior(rawValue: userDefaults.string(forKey: Keys.idleBehavior) ?? "") ?? .keepAlive4W
        let savedGear = userDefaults.object(forKey: Keys.manualGear) != nil
            ? min(max(userDefaults.integer(forKey: Keys.manualGear), 0), 8)
            : 2
        let savedManualDiablo = userDefaults.bool(forKey: Keys.manualDiablo)
        let savedAntiCond = userDefaults.object(forKey: Keys.antiCondensationEnabled) != nil
            ? userDefaults.bool(forKey: Keys.antiCondensationEnabled)
            : true
        let savedSimpleFloor = userDefaults.object(forKey: Keys.simpleFloorTempC) != nil
            ? min(max(userDefaults.double(forKey: Keys.simpleFloorTempC), -5.0), 35.0)
            : 21.0
        let savedUseAmbientDew = userDefaults.bool(forKey: Keys.useAmbientDewPointMode)
        let savedPreset = HumidityPresetKind(rawValue: userDefaults.string(forKey: Keys.presetKind) ?? "") ?? .airConditioned
        let savedAmbient = userDefaults.object(forKey: Keys.customAmbientC) != nil
            ? userDefaults.double(forKey: Keys.customAmbientC)
            : 25.0
        let savedHumidity = userDefaults.object(forKey: Keys.customHumidity) != nil
            ? userDefaults.double(forKey: Keys.customHumidity)
            : 55.0
        let savedAutoSleepOff = userDefaults.object(forKey: Keys.autoTurnOffOnSleep) != nil
            ? userDefaults.bool(forKey: Keys.autoTurnOffOnSleep)
            : true
        let savedTurnOffOnQuit = userDefaults.object(forKey: Keys.turnOffOnQuit) != nil
            ? userDefaults.bool(forKey: Keys.turnOffOnQuit)
            : true
        let savedRGBKind = RGBPresetKind(rawValue: userDefaults.string(forKey: Keys.rgbModeKind) ?? "") ?? .rainbow
        let savedLastLitRGB = RGBPresetKind(rawValue: userDefaults.string(forKey: Keys.lastLitRGBModeKind) ?? "") ?? .rainbow
        let savedR = userDefaults.object(forKey: Keys.rgbR) != nil ? userDefaults.integer(forKey: Keys.rgbR) : 0
        let savedG = userDefaults.object(forKey: Keys.rgbG) != nil ? userDefaults.integer(forKey: Keys.rgbG) : 185
        let savedB = userDefaults.object(forKey: Keys.rgbB) != nil ? userDefaults.integer(forKey: Keys.rgbB) : 255
        let savedHeroVisualMode = HeroVisualMode(rawValue: userDefaults.string(forKey: Keys.heroVisualMode) ?? "") ?? .interactive3D
        let savedLowPower3DVisuals = userDefaults.bool(forKey: Keys.lowPower3DVisuals)
        let savedDefaultColorway = CoolerColorway(rawValue: userDefaults.string(forKey: Keys.defaultColorway) ?? "") ?? .carbonBlack
        let activePeripheralID = bleManager.activePeripheralID
        let initialActiveDevice: SavedCoolerDevice? = activePeripheralID
            .flatMap { activeID in loadedDevices.first(where: { $0.id == activeID }) }
            ?? loadedDevices.first
        let initialColorway = initialActiveDevice?.colorway ?? savedDefaultColorway

        self.curveConfig = loadedCurve
        self.dewPointConfig = loadedDewConfig
        self.savedDevices = loadedDevices
        self.isPowerEnabled = savedPower
        self.activeControlStyle = savedStyle
        self.idleBehavior = savedIdleBehavior
        self.manualGear = savedGear
        self.manualDiablo = savedManualDiablo
        self.antiCondensationEnabled = savedAntiCond
        self.simpleFloorTempC = savedSimpleFloor
        self.useAmbientDewPointMode = savedUseAmbientDew
        self.selectedPresetKind = savedPreset
        self.customAmbientC = savedAmbient
        self.customHumidityPercent = savedHumidity
        self.autoTurnOffOnSleep = savedAutoSleepOff
        self.turnOffOnQuit = savedTurnOffOnQuit
        self.rgbModeKind = savedRGBKind
        self.lastLitRGBModeKind = savedLastLitRGB == .off ? .rainbow : savedLastLitRGB
        self.rgbColor = Color(
            red: Double(min(max(savedR, 0), 255)) / 255.0,
            green: Double(min(max(savedG, 0), 255)) / 255.0,
            blue: Double(min(max(savedB, 0), 255)) / 255.0
        )
        self.heroVisualMode = savedHeroVisualMode
        self.lowPower3DVisuals = savedLowPower3DVisuals
        self.activeColorway = initialColorway

        let initialControlMode: ControlMode
        if !savedPower {
            initialControlMode = .off
        } else {
            switch savedStyle {
            case .auto:
                initialControlMode = .auto
            case .manual:
                initialControlMode = .manual(
                    gear: savedGear,
                    diablo: savedManualDiablo,
                    enforceCondensationGuard: savedAntiCond
                )
            case .firmwareAI:
                initialControlMode = .firmwareAI
            }
        }
        self.controller = CoolingController(initialMode: initialControlMode, curveConfig: loadedCurve)

        self.isBootstrapping = false

        refreshLaunchAtLoginStatus()
        wireBLEManager()
        installWorkspaceLifecycleHooks()
        syncMenuBarSymbol()
        recomputeControlLoopSchedule()
    }

    deinit {
        controlTimer?.cancel()
        controlTimer = nil
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
    }

    // MARK: Computed Models & Friendly Consumer Copy

    var isRGBEnabled: Bool {
        get { rgbModeKind != .off }
        set {
            if newValue {
                rgbModeKind = (lastLitRGBModeKind == .off ? .rainbow : lastLitRGBModeKind)
            } else {
                rgbModeKind = .off
            }
        }
    }

    var selectedProtectionStrength: ProtectionStrength? {
        guard !useAmbientDewPointMode else { return nil }
        for level in ProtectionStrength.allCases {
            if abs(simpleFloorTempC - level.floorTempC) < 0.25 {
                return level
            }
        }
        return nil
    }

    func selectProtectionStrength(_ strength: ProtectionStrength) {
        antiCondensationEnabled = true
        useAmbientDewPointMode = false
        simpleFloorTempC = strength.floorTempC
    }

    var activeHumidityPreset: HumidityPreset {
        switch selectedPresetKind {
        case .conservative21: return .conservative21
        case .dry: return .dry
        case .airConditioned: return .airConditioned
        case .humidRainy: return .humidRainy
        case .monsoon: return .monsoon
        case .custom: return .custom(ambientC: customAmbientC, relativeHumidity: customHumidityPercent)
        }
    }

    var activeManualFloorOverride: Double? {
        useAmbientDewPointMode ? nil : simpleFloorTempC
    }

    var activeControlMode: ControlMode {
        guard isPowerEnabled else { return .off }
        switch activeControlStyle {
        case .auto:
            return .auto
        case .manual:
            return .manual(
                gear: manualGear,
                diablo: manualDiablo && bleManager.telemetry.supportsDiabloByPD,
                enforceCondensationGuard: antiCondensationEnabled
            )
        case .firmwareAI:
            return .firmwareAI
        }
    }

    var activeRGBMode: CoolerRGBMode {
        let rgb = Self.extractRGBBytes(from: rgbColor)
        switch rgbModeKind {
        case .off: return .off
        case .rainbow: return .rainbow
        case .colorBreath: return .colorBreath
        case .monoBreath: return .monoBreath(r: rgb.r, g: rgb.g, b: rgb.b)
        case .solid: return .solid(r: rgb.r, g: rgb.g, b: rgb.b)
        }
    }

    var activeRGBDisplayColor: Color? {
        switch rgbModeKind {
        case .off: return nil
        case .rainbow, .colorBreath: return .cyan
        case .monoBreath, .solid: return rgbColor
        }
    }

    var activeSavedDevice: SavedCoolerDevice? {
        if let activeID = bleManager.activePeripheralID,
           let matched = savedDevices.first(where: { $0.id == activeID })
        {
            return matched
        }
        if let selectedID = selectedDeviceID,
           let matched = savedDevices.first(where: { $0.id == selectedID })
        {
            return matched
        }
        return savedDevices.first
    }

    var activeDeviceModel: CoolerModelDescriptor {
        activeSavedDevice?.model ?? .redMagic8Pro
    }

    var activeDeviceTitle: String {
        activeSavedDevice?.customName
            ?? "Macool 8 Pro"
    }

    var displayFirmwareVersion: String? {
        if bleManager.connectionState.isConnected,
           let live = Self.normalizedVersionString(bleManager.telemetry.firmwareVersion)
        {
            return live
        }
        return Self.normalizedVersionString(activeSavedDevice?.firmwareVersion)
            ?? Self.normalizedVersionString(bleManager.telemetry.firmwareVersion)
    }

    var displayHardwareVersion: String? {
        if bleManager.connectionState.isConnected,
           let live = Self.normalizedVersionString(bleManager.telemetry.hardwareVersion)
        {
            return live
        }
        return Self.normalizedVersionString(activeSavedDevice?.hardwareVersion)
            ?? Self.normalizedVersionString(bleManager.telemetry.hardwareVersion)
    }

    func displayFirmwareVersion(for device: SavedCoolerDevice) -> String? {
        if bleManager.activePeripheralID == device.id,
           bleManager.connectionState.isConnected,
           let live = Self.normalizedVersionString(bleManager.telemetry.firmwareVersion)
        {
            return live
        }
        return Self.normalizedVersionString(device.firmwareVersion)
    }

    func displayHardwareVersion(for device: SavedCoolerDevice) -> String? {
        if bleManager.activePeripheralID == device.id,
           bleManager.connectionState.isConnected,
           let live = Self.normalizedVersionString(bleManager.telemetry.hardwareVersion)
        {
            return live
        }
        return Self.normalizedVersionString(device.hardwareVersion)
    }

    static func formattedVersionLine(fw: String?, hw: String?) -> String? {
        let cleanFW = normalizedVersionString(fw)
        let cleanHW = normalizedVersionString(hw)
        switch (cleanFW, cleanHW) {
        case let (f?, h?):
            return "FW \(f) · HW \(h)"
        case let (f?, nil):
            return "FW \(f)"
        case let (nil, h?):
            return "HW \(h)"
        case (nil, nil):
            return nil
        }
    }

    private static func normalizedVersionString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    var isUserPaused: Bool {
        (cachedLatestOutput ?? latestOutput)?.isUserPaused ?? controller.isUserPaused
    }

    var isActivelyCooling: Bool {
        guard bleManager.connectionState.isConnected else { return false }
        let t = bleManager.telemetry
        let output = cachedLatestOutput ?? latestOutput
        return !t.isHardwareStopped && ((output?.targetPowerOn ?? false) || (t.watts ?? 0) >= 3 || (t.fanRPM ?? 0) > 500)
    }

    var isDiabloActive: Bool {
        guard isActivelyCooling else { return false }
        let output = cachedLatestOutput ?? latestOutput
        return output?.targetDiablo == true || bleManager.telemetry.diabloModeEnabled == true
    }

    var ambientMood: CoolerAmbientMood {
        let output = cachedLatestOutput ?? latestOutput
        if bleManager.telemetry.activeAlert != nil
            || (antiCondensationEnabled && output?.dewPointEvaluation.zone == .trip)
        {
            return .warning
        }
        if bleManager.connectionState == .yieldedToPhone {
            return .yielded
        }
        if isDiabloActive {
            return .diablo
        }
        if isActivelyCooling {
            return .cooling
        }
        return .idle
    }

    var effectiveFloorSummary: (floorC: Double, dewPointC: Double?, warning: String?) {
        DewPointGuard.effectiveFloor(
            preset: activeHumidityPreset,
            config: dewPointConfig,
            manualFloorOverrideC: activeManualFloorOverride
        )
    }

    /// Plain-Chinese one-line status for the Master Cooling Power Switch card.
    var powerStatusSubtitle: String {
        if !isPowerEnabled {
            return "已关闭制冷，仅保留温度监测"
        }
        if isUserPaused {
            return "机身按键已暂停，点击恢复即可继续"
        }
        if latestOutput?.stage == .breezeWarmup {
            return "柔风回温中（1–2W 纯吹风防凝水，灯效保持开启）"
        }
        if latestOutput?.isSoakBackCooldownActive == true {
            return "正在低档吹散余热，保护机身温度平稳"
        }
        if antiCondensationEnabled,
           activeControlStyle != .firmwareAI,
           let zone = latestOutput?.dewPointEvaluation.zone,
           zone == .trip || zone == .cooldownLockout
        {
            let stageText = friendlyStageName(latestOutput?.stage ?? .s0)
            return "防结露恒温守护中 · \(stageText)"
        }
        switch activeControlStyle {
        case .auto:
            let stage = latestOutput?.stage ?? .s0
            if stage == .off {
                return "智能联动 · 电脑温度凉爽，已待机"
            }
            return "智能联动运行中 · 自动匹配 \(friendlyStageName(stage))"
        case .manual:
            if manualDiablo && bleManager.telemetry.supportsDiabloByPD {
                return "手动控档 · 破坏神 37W 全速运行中"
            }
            let gear = CoolerGear.clamped(gearNumber: manualGear)
            if gear == .gear0 {
                return "手动控档 · 0 档极静微冷（约 4W）"
            }
            return "手动控档 · \(gear.rawValue) 档运行中（约 \(gear.nominalWatts)W）"
        case .firmwareAI:
            return "固件 AI 恒温运行中 · 目标冷板约 15–16°C"
        }
    }

    /// Plain-Chinese compact summary for the 防结露保护 quick switch row.
    var protectionShortSummary: String {
        guard antiCondensationEnabled else {
            return "已关闭 · 低温可能凝结水珠"
        }
        let floor = Int((latestOutput?.dewPointEvaluation.effectiveFloorC ?? effectiveFloorSummary.floorC).rounded())
        if useAmbientDewPointMode {
            return "自动露点 · 不低于 \(floor)°C"
        }
        if let strength = selectedProtectionStrength {
            return "\(strength.title) · 不低于 \(floor)°C"
        }
        return "自定义 · 不低于 \(floor)°C"
    }

    func friendlyStageName(_ stage: CoolingStage) -> String {
        switch stage {
        case .off: return "已停机"
        case .breezeWarmup: return "柔风回温 (1–2W)"
        case .s0: return "0 档 · 4W"
        case .s1: return "1 档 · 9W"
        case .s2: return "2 档 · 16W"
        case .s3: return "3 档 · 23W"
        case .s4: return "4 档 · 27W"
        case .s5: return "6 档 · 29W"
        case .s6: return "8 档 · 32W"
        case .turboDiablo: return "破坏神 37W"
        case .firmwareAI: return "固件 AI 恒温"
        }
    }

    static func friendlyPresetName(_ preset: CurvePreset) -> String {
        switch preset {
        case .quiet: return "安静日常"
        case .balanced: return "均衡推荐"
        case .performance: return "性能满血"
        case .custom: return "自定义"
        }
    }

    static func friendlyPresetSubtitle(_ preset: CurvePreset) -> String {
        switch preset {
        case .quiet: return "高负载再加速，更安静"
        case .balanced: return "日常与重负载兼顾"
        case .performance: return "提早介入，压低机身温度"
        case .custom: return "按你的习惯微调"
        }
    }

    // MARK: Minimalist Menu Bar Icon (Decoupled via MenuBarStatusModel)

    private func computeMenuBarSymbolName(
        connectionState: BLEConnectionState? = nil,
        telemetry: CoolerTelemetry? = nil,
        output: ControllerOutput? = nil
    ) -> String {
        let state = connectionState ?? bleManager.connectionState
        let t = telemetry ?? bleManager.telemetry
        let out = output ?? cachedLatestOutput ?? latestOutput

        if t.activeAlert != nil
            || (antiCondensationEnabled && out?.dewPointEvaluation.zone == .trip)
        {
            return "exclamationmark.triangle.fill"
        }
        switch state {
        case .ready:
            let paused = out?.isUserPaused ?? controller.isUserPaused
            if paused {
                return "pause.circle"
            }
            let activelyCooling = !t.isHardwareStopped && ((out?.targetPowerOn ?? false) || (t.watts ?? 0) >= 3 || (t.fanRPM ?? 0) > 500)
            let diabloActive = activelyCooling && (out?.targetDiablo == true || t.diabloModeEnabled == true)
            if diabloActive {
                return "flame.fill"
            }
            return activelyCooling ? "snowflake" : "fan"
        case .yieldedToPhone:
            return "iphone.radiowaves.left.and.right"
        case .scanning, .connecting, .discovering:
            return "dot.radiowaves.left.and.right"
        case .bluetoothUnavailable:
            return "bolt.slash"
        case .disconnected, .sleeping:
            return "snowflake"
        }
    }

    private func syncMenuBarSymbol(
        connectionState: BLEConnectionState? = nil,
        telemetry: CoolerTelemetry? = nil,
        output: ControllerOutput? = nil
    ) {
        let next = computeMenuBarSymbolName(
            connectionState: connectionState,
            telemetry: telemetry,
            output: output
        )
        if menuBarStatus.symbolName != next {
            menuBarStatus.symbolName = next
        }
    }

    // MARK: Curve Customization Helpers

    func applyCurvePreset(_ preset: CurvePreset) {
        guard preset != .custom else { return }
        var updated = ThermalCurveConfig.preset(preset)
        updated.metricMode = curveConfig.metricMode
        curveConfig = updated.validated()
    }

    func resetCurveToBalanced() {
        curveConfig = .balanced
    }

    func updateCurvePoint(stage: CoolingStage, triggerTempC: Double? = nil, gear: Int? = nil) {
        var updated = curveConfig
        updated.preset = .custom
        if let idx = updated.points.firstIndex(where: { $0.stage == stage }) {
            let current = updated.points[idx]
            updated.points[idx] = ThermalCurvePoint(
                stage: stage,
                triggerTempC: triggerTempC ?? current.triggerTempC,
                gear: stage == .turboDiablo ? 8 : (gear ?? current.gear),
                isDiablo: stage == .turboDiablo
            )
        }
        curveConfig = updated.validated()
    }

    func resetSafetyToDefaults() {
        antiCondensationEnabled = true
        idleBehavior = .keepAlive4W
        useAmbientDewPointMode = false
        simpleFloorTempC = ProtectionStrength.standard.floorTempC
        dewPointConfig = .default
        selectedPresetKind = .airConditioned
    }

    // MARK: Multi-Device Management Actions

    func addAndConnect(discovered: DiscoveredCooler, customName: String) {
        guard discovered.model.isSupported else { return }
        let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Macool 8 Pro" : trimmed

        let device = SavedCoolerDevice(
            id: discovered.id,
            customName: finalName,
            bleName: discovered.bleName,
            modelId: discovered.model.id,
            firmwareVersion: nil,
            hardwareVersion: nil,
            lastConnectedAt: Date(),
            colorway: activeColorway
        )
        selectedDeviceID = discovered.id
        upsertSavedDevice(device)
        bleManager.connect(to: discovered.id)
    }

    func selectDevice(_ device: SavedCoolerDevice) {
        guard device.model.isSupported else { return }
        selectedDeviceID = device.id
        let resolvedColorway = savedDevices.first(where: { $0.id == device.id })?.colorway ?? device.colorway
        syncColorwayFromDevice(resolvedColorway)
        bleManager.connect(to: device.id)
    }

    func setActiveColorway(_ colorway: CoolerColorway) {
        if activeColorway != colorway {
            activeColorway = colorway
        } else {
            userDefaults.set(colorway.rawValue, forKey: Keys.defaultColorway)
            persistActiveDeviceColorway(colorway)
        }
    }

    func setDeviceColorway(id: UUID, colorway: CoolerColorway) {
        if let idx = savedDevices.firstIndex(where: { $0.id == id }) {
            if savedDevices[idx].colorway != colorway {
                savedDevices[idx].colorway = colorway
                persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
            }
        }
        if activeSavedDevice?.id == id {
            if activeColorway != colorway {
                syncColorwayFromDevice(colorway)
            } else {
                userDefaults.set(colorway.rawValue, forKey: Keys.defaultColorway)
            }
        }
    }

    func renameDevice(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = savedDevices.firstIndex(where: { $0.id == id }) {
            savedDevices[idx].customName = trimmed
            persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        }
    }

    func removeDevice(id: UUID) {
        savedDevices.removeAll { $0.id == id }
        if selectedDeviceID == id {
            selectedDeviceID = nil
        }
        persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        bleManager.forgetPeripheral(id: id)
        if let remainingActive = activeSavedDevice {
            syncColorwayFromDevice(remainingActive.colorway)
        }
    }

    private func upsertSavedDevice(_ device: SavedCoolerDevice) {
        let resolvedColorway: CoolerColorway
        if let idx = savedDevices.firstIndex(where: { $0.id == device.id }) {
            var existing = savedDevices[idx]
            existing.customName = device.customName
            existing.bleName = device.bleName
            if let fw = Self.normalizedVersionString(device.firmwareVersion) { existing.firmwareVersion = fw }
            if let hw = Self.normalizedVersionString(device.hardwareVersion) { existing.hardwareVersion = hw }
            existing.lastConnectedAt = device.lastConnectedAt ?? existing.lastConnectedAt
            savedDevices[idx] = existing
            resolvedColorway = existing.colorway
        } else {
            savedDevices.insert(device, at: 0)
            resolvedColorway = device.colorway
        }
        persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        if activeSavedDevice?.id == device.id {
            syncColorwayFromDevice(resolvedColorway)
        }
    }

    private func syncActiveDeviceRecordFromBLE() {
        guard let peripheralID = bleManager.activePeripheralID else { return }
        selectedDeviceID = peripheralID
        let bleName = bleManager.discoveredName ?? RedMagic8ProDiscovery.expectedDeviceName
        let fw = Self.normalizedVersionString(bleManager.telemetry.firmwareVersion)
        let hw = Self.normalizedVersionString(bleManager.telemetry.hardwareVersion)
        if let idx = savedDevices.firstIndex(where: { $0.id == peripheralID }) {
            savedDevices[idx].bleName = bleName
            if let fw { savedDevices[idx].firmwareVersion = fw }
            if let hw { savedDevices[idx].hardwareVersion = hw }
            savedDevices[idx].lastConnectedAt = Date()
            persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
            syncColorwayFromDevice(savedDevices[idx].colorway)
        } else {
            let newDevice = SavedCoolerDevice(
                id: peripheralID,
                customName: "Macool 8 Pro",
                bleName: bleName,
                modelId: CoolerModelDescriptor.redMagic8Pro.id,
                firmwareVersion: fw,
                hardwareVersion: hw,
                lastConnectedAt: Date(),
                colorway: activeColorway
            )
            savedDevices.insert(newDevice, at: 0)
            persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        }
    }

    private func persistDeviceVersionsIfNeeded(
        telemetry: CoolerTelemetry,
        connectionState: BLEConnectionState? = nil
    ) {
        let state = connectionState ?? bleManager.connectionState
        guard state == .ready,
              let activeID = bleManager.activePeripheralID,
              let idx = savedDevices.firstIndex(where: { $0.id == activeID })
        else { return }

        let fw = Self.normalizedVersionString(telemetry.firmwareVersion)
        let hw = Self.normalizedVersionString(telemetry.hardwareVersion)
        var changed = false
        if let fw, savedDevices[idx].firmwareVersion != fw {
            savedDevices[idx].firmwareVersion = fw
            changed = true
        }
        if let hw, savedDevices[idx].hardwareVersion != hw {
            savedDevices[idx].hardwareVersion = hw
            changed = true
        }
        if changed {
            persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        }
    }

    private func persistActiveDeviceColorway(_ colorway: CoolerColorway) {
        guard let activeID = activeSavedDevice?.id,
              let idx = savedDevices.firstIndex(where: { $0.id == activeID })
        else { return }
        if savedDevices[idx].colorway != colorway {
            savedDevices[idx].colorway = colorway
            persistCodable(savedDevices, forKey: Keys.savedDevicesJSON)
        }
    }

    private func syncColorwayFromDevice(_ colorway: CoolerColorway) {
        guard activeColorway != colorway else { return }
        isSyncingColorwayFromDevice = true
        activeColorway = colorway
        isSyncingColorwayFromDevice = false
    }

    // MARK: User Actions

    func resumeFromUserPause() {
        controller.resumeFromUserPause()
        tickControlLoop(forceBLE: true)
    }

    func setManualGearDirectly(_ gear: Int) {
        isPowerEnabled = true
        activeControlStyle = .manual
        manualDiablo = false
        manualGear = min(max(gear, 0), 8)
    }

    func setManualDiabloEnabled(_ enabled: Bool) {
        guard bleManager.telemetry.supportsDiabloByPD else { return }
        if enabled {
            isPowerEnabled = true
            activeControlStyle = .manual
            manualGear = 8
            manualDiablo = true
        } else {
            manualDiablo = false
        }
    }

    func applyRGBPreference() {
        guard !isBootstrapping else { return }
        guard bleManager.connectionState == .ready else { return }
        bleManager.setRGB(activeRGBMode)
    }

    func setRGBPresetColor(r: UInt8, g: UInt8, b: UInt8) {
        rgbColor = Color(
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0
        )
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            refreshLaunchAtLoginStatus()
            Self.persistenceLogger.error("Failed to update Login Item registration: \(error.localizedDescription, privacy: .public)")
            launchAtLoginError = "无法更新开机自启：\(error.localizedDescription)（请确认从 Macool.app 启动）"
        }
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func handleApplicationWillTerminate() {
        controlTimer?.cancel()
        controlTimer = nil
        currentControlSchedule = .paused

        guard turnOffOnQuit else { return }
        let stopOutput = controller.emergencyStop()
        cachedLatestOutput = stopOutput
        latestOutput = stopOutput
        syncMenuBarSymbol(output: stopOutput)
        bleManager.flushAndTurnOffForTermination(timeout: 0.6)
    }

    func runGear0SafetyProbe() {
        bleManager.runGuardedGear0Probe { [weak self] _ in
            guard let self else { return }
            self.tickControlLoop(forceBLE: true)
        }
    }

    // MARK: Window, Popover & Diagnostics Lifecycle Hooks

    func notifyMainWindowOpenChanged(_ isOpen: Bool) {
        guard isMainWindowOpen != isOpen else { return }
        isMainWindowOpen = isOpen

        if isOpen {
            syncPublishedRuntimeStateFromCache(includeHistory: true)
            if selectedTab == .diagnostics {
                setDiagnosticsTabActiveInternal(true)
            }
            objectWillChange.send()
            if !bleManager.connectionState.isConnected && !bleManager.isYieldedToPhone && !isSystemSleeping {
                bleManager.resetReconnectBackoffAndRetryIfNeeded()
            }
            recomputeControlLoopSchedule()
            scheduleImmediateThermalTick(forceBLE: false)
        } else {
            if isDiagnosticsTabActive {
                setDiagnosticsTabActiveInternal(false)
            }
            recomputeControlLoopSchedule()
        }
    }

    func notifyMenuBarPopoverOpenChanged(_ isOpen: Bool) {
        guard isMenuBarPopoverOpen != isOpen else { return }
        isMenuBarPopoverOpen = isOpen

        if isOpen {
            syncPublishedRuntimeStateFromCache(includeHistory: false)
            objectWillChange.send()
            if !bleManager.connectionState.isConnected && !bleManager.isYieldedToPhone && !isSystemSleeping {
                bleManager.resetReconnectBackoffAndRetryIfNeeded()
            }
            recomputeControlLoopSchedule()
            scheduleImmediateThermalTick(forceBLE: false)
        } else {
            recomputeControlLoopSchedule()
        }
    }

    func notifyDiagnosticsTabActive(_ isActive: Bool) {
        let effective = isActive && isMainWindowOpen
        guard isDiagnosticsTabActive != effective else { return }
        setDiagnosticsTabActiveInternal(effective)
        recomputeControlLoopSchedule()
        if effective {
            scheduleImmediateThermalTick(forceBLE: false)
        }
    }

    private func setDiagnosticsTabActiveInternal(_ isActive: Bool) {
        isDiagnosticsTabActive = isActive
        includeDiagnosticsKeysFlag.set(isActive)
        bleManager.setDiagnosticsCaptureEnabled(isActive)
        if isActive {
            bleManager.syncEventLogSnapshot()
        }
    }

    private func syncPublishedRuntimeStateFromCache(includeHistory: Bool) {
        if let cachedThermal = cachedLatestThermal, latestThermal != cachedThermal {
            latestThermal = cachedThermal
        }
        if let cachedOutput = cachedLatestOutput, latestOutput != cachedOutput {
            latestOutput = cachedOutput
        }
        if includeHistory {
            telemetryHistory = historyBuffer
        }
    }

    // MARK: Diagnostics Export

    func buildDiagnosticsReport() -> String {
        bleManager.syncEventLogSnapshot()
        let freshThermal = thermalMonitor.sample(includeDiagnosticsKeys: true)
        cachedLatestThermal = freshThermal
        if isAnyUIVisible {
            latestThermal = freshThermal
        }

        let formatter = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("# Macool — macOS 综合实机诊断报告")
        lines.append("- 生成时间: \(formatter.string(from: Date()))")
        lines.append("- 当前设备: \(activeDeviceTitle) (\(activeColorway.displayName) · \(heroVisualMode.displayName)\(lowPower3DVisuals ? " [3D节能]" : ""), 已保存设备数: \(savedDevices.count))")
        lines.append("- 版本信息: FW \(displayFirmwareVersion ?? "--") (0x2A28) | HW \(displayHardwareVersion ?? "--") (0x2A26)")
        lines.append("- 制冷总开关: \(isPowerEnabled ? "开" : "关") | 控制方式: \(activeControlStyle.displayName) | 待机策略: \(idleBehavior.displayName) | 曲线预设: \(Self.friendlyPresetName(curveConfig.preset)) | 指标: \(curveConfig.metricMode.displayName)")
        lines.append("- 防结露开关: \(antiCondensationEnabled ? "开" : "关") | 自动露点模式: \(useAmbientDewPointMode ? "开" : "关 (简洁底线 \(Int(simpleFloorTempC))°C)")")
        lines.append("- 曲线参数: 滞回 \(String(format: "%.1f°C", curveConfig.hysteresisC)), 驻留 \(Int(curveConfig.minimumDwellSeconds))s, 升/降防抖 \(Int(curveConfig.stepUpDebounceSeconds))/\(Int(curveConfig.stepDownDebounceSeconds))s, 退坡 \(Int(curveConfig.soakBackSeconds))s, EMA α=\(String(format: "%.2f", curveConfig.emaAlpha))")
        if let output = cachedLatestOutput ?? latestOutput {
            lines.append("- 控制阶段: \(output.stage.displayName) | targetFirmwareAI=\(output.targetFirmwareAI) (\(output.statusSummary))")
            lines.append("- 硬件按键暂停: \(output.isUserPaused ? "是" : "否") | 退坡散余热: \(output.isSoakBackCooldownActive ? "是" : "否")")
            let eval = output.dewPointEvaluation
            let dewStr = eval.dewPointC.map { String(format: "%.1f°C", $0) } ?? "N/A"
            let marginStr = eval.marginC.map { String(format: "%+.1f°C", $0) } ?? "N/A"
            lines.append("- 防结露状态: \(eval.zone.rawValue) | 露点: \(dewStr) | 底线: \(String(format: "%.1f°C", eval.effectiveFloorC)) | 裕量: \(marginStr)")
        }

        lines.append("")
        lines.append("## Mac 热传感器快照 (\(freshThermal.source.rawValue))")
        lines.append("- CPU P-Core Peak: \(String(format: "%.2f°C", freshThermal.cpuPeakC))")
        lines.append("- CPU E-Core Mean: \(String(format: "%.2f°C", freshThermal.cpuECoreMeanC))")
        lines.append("- GPU Peak: \(String(format: "%.2f°C", freshThermal.gpuPeakC))")
        lines.append("- 选定指标 Raw / EMA (\(freshThermal.metricMode.shortName)): \(String(format: "%.2f°C", freshThermal.activeMetricRawC)) / \(String(format: "%.2f°C", freshThermal.activeMetricEmaC))")
        if let chassis = freshThermal.chassisC {
            lines.append("- 机身外壳 (Ts0P/Ts1P): \(String(format: "%.2f°C", chassis))")
        }
        if let battery = freshThermal.batteryC {
            lines.append("- 电池温度 (TB0T): \(String(format: "%.2f°C", battery))")
        }
        if let power = freshThermal.systemPowerW {
            lines.append("- 整机功耗 (PSTR): \(String(format: "%.2f W", power))")
        }
        lines.append("- 有效传感器数: \(freshThermal.sensorCount) | 采样耗时: \(String(format: "%.2f ms", freshThermal.pollDurationMs))")

        lines.append("")
        lines.append(bleManager.formattedDiagnosticsSnapshot())
        return lines.joined(separator: "\n")
    }

    func copyDiagnosticsToClipboard() {
        let report = buildDiagnosticsReport()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(report, forType: .string)

        copiedDiagnosticsNotice = true
        copiedNoticeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.copiedDiagnosticsNotice = false
        }
        copiedNoticeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
    }

    // MARK: Internal Wiring (Targeted BLE Subscriptions — Zero Broad Forwarding)

    private func wireBLEManager() {
        bleManager.$connectionState
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newState in
                guard let self else { return }
                if self.isAnyUIVisible {
                    self.objectWillChange.send()
                }
                self.syncMenuBarSymbol(connectionState: newState)
                self.recomputeControlLoopSchedule(connectionState: newState)
            }
            .store(in: &cancellables)

        bleManager.$telemetry
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newTelemetry in
                guard let self else { return }
                if self.isAnyUIVisible {
                    self.objectWillChange.send()
                }
                self.syncMenuBarSymbol(telemetry: newTelemetry)

                if newTelemetry.firmwareVersion != nil || newTelemetry.hardwareVersion != nil {
                    Task { @MainActor [weak self] in
                        self?.persistDeviceVersionsIfNeeded(telemetry: newTelemetry)
                    }
                }
            }
            .store(in: &cancellables)

        bleManager.$isYieldedToPhone
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isYielded in
                guard let self else { return }
                if self.isAnyUIVisible {
                    self.objectWillChange.send()
                }
                self.recomputeControlLoopSchedule(isYielded: isYielded)
            }
            .store(in: &cancellables)

        bleManager.$discoveredName
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isAnyUIVisible else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$discoveredCoolers
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.showAddCoolerSheet else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$isDiscoveryScanning
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.showAddCoolerSheet else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$rssi
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.isDiagnosticsTabActive else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$isRunningGear0Probe
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.isDiagnosticsTabActive else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$lastGear0ProbeResult
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.isDiagnosticsTabActive else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$eventLog
            .dropFirst()
            .sink { [weak self] _ in
                guard let self, self.isMainWindowOpen, self.isDiagnosticsTabActive else { return }
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        bleManager.$activePeripheralID
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] activeID in
                guard let self else { return }
                if self.isAnyUIVisible {
                    self.objectWillChange.send()
                }
                guard let activeID else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.selectedDeviceID = activeID
                    if let matched = self.savedDevices.first(where: { $0.id == activeID }) {
                        self.syncColorwayFromDevice(matched.colorway)
                    }
                }
            }
            .store(in: &cancellables)

        bleManager.onColdPlateTempChanged = { [weak self] _ in
            guard let self else { return }
            self.handleColdPlateTempChanged()
        }

        bleManager.onUnexpectedHardwareStop = { [weak self] in
            guard let self else { return }
            self.controller.notifyHardwareButtonStopped()
            self.stepControlWithoutSMC(forceBLE: false)
        }

        bleManager.onProtectionAlert = { [weak self] alert in
            guard let self else { return }
            self.bleManager.acknowledgeProtectionAlert(eventId: alert.eventId)
            if alert.type == .subcooling {
                self.stepControlWithoutSMC(forceBLE: true)
            }
        }

        bleManager.onReady = { [weak self] in
            guard let self else { return }
            self.syncActiveDeviceRecordFromBLE()
            if self.userDefaults.bool(forKey: Keys.hasRGBPreference) {
                self.bleManager.setRGB(self.activeRGBMode)
            }
            self.recomputeControlLoopSchedule()
            if self.isPowerEnabled && self.activeControlStyle == .auto {
                self.scheduleImmediateThermalTick(forceBLE: true)
            } else {
                self.stepControlWithoutSMC(forceBLE: true)
            }
        }
    }

    private func installWorkspaceLifecycleHooks() {
        let center = NSWorkspace.shared.notificationCenter

        let sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSystemSleeping = true
                self.recomputeControlLoopSchedule()
                guard self.autoTurnOffOnSleep else { return }
                let stopOutput = self.controller.emergencyStop()
                self.cachedLatestOutput = stopOutput
                if self.isAnyUIVisible {
                    self.latestOutput = stopOutput
                }
                self.syncMenuBarSymbol(output: stopOutput)
                self.bleManager.handleSystemWillSleep()
            }
        }

        let powerOffObserver = center.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSystemSleeping = true
                self.recomputeControlLoopSchedule()
                guard self.autoTurnOffOnSleep else { return }
                let stopOutput = self.controller.emergencyStop()
                self.cachedLatestOutput = stopOutput
                if self.isAnyUIVisible {
                    self.latestOutput = stopOutput
                }
                self.syncMenuBarSymbol(output: stopOutput)
                self.bleManager.handleSystemWillSleep()
            }
        }

        let wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSystemSleeping = false
                self.thermalMonitor.resetEMA()
                self.bleManager.handleSystemDidWake()
                self.bleManager.resetReconnectBackoffAndRetryIfNeeded()
                self.recomputeControlLoopSchedule()
                if self.isAnyUIVisible {
                    self.scheduleImmediateThermalTick(forceBLE: false)
                }
            }
        }

        workspaceObservers = [sleepObserver, powerOffObserver, wakeObserver]
    }

    // MARK: Adaptive Background Control Loop (Off-Main .utility DispatchSourceTimer)

    private func desiredControlLoopSchedule(
        connectionState: BLEConnectionState? = nil,
        isYielded: Bool? = nil
    ) -> ControlLoopSchedule {
        if isSystemSleeping {
            return .paused
        }

        if isMainWindowOpen || isMenuBarPopoverOpen {
            return .activeWithSMC(intervalSeconds: 2.0, leewayMs: 400)
        }

        let state = connectionState ?? bleManager.connectionState
        let yielded = isYielded ?? bleManager.isYieldedToPhone
        guard state == .ready, !yielded, isPowerEnabled else {
            return .paused
        }

        switch activeControlStyle {
        case .auto:
            return .activeWithSMC(intervalSeconds: 3.5, leewayMs: 1000)
        case .manual:
            if antiCondensationEnabled {
                return .backgroundManualSafetyOnly(intervalSeconds: 10.0, leewayMs: 2500)
            }
            return .paused
        case .firmwareAI:
            return .paused
        }
    }

    private func recomputeControlLoopSchedule(
        connectionState: BLEConnectionState? = nil,
        isYielded: Bool? = nil
    ) {
        let desired = desiredControlLoopSchedule(
            connectionState: connectionState,
            isYielded: isYielded
        )
        guard desired != currentControlSchedule else { return }

        controlTimer?.cancel()
        controlTimer = nil
        currentControlSchedule = desired

        switch desired {
        case .paused:
            return

        case let .activeWithSMC(intervalSeconds, leewayMs):
            let timer = DispatchSource.makeTimerSource(flags: [], queue: controlQueue)
            timer.schedule(
                deadline: .now() + intervalSeconds,
                repeating: intervalSeconds,
                leeway: .milliseconds(leewayMs)
            )
            let monitor = self.thermalMonitor
            let diagFlag = self.includeDiagnosticsKeysFlag
            timer.setEventHandler { [weak self] in
                let includeDiag = diagFlag.get()
                let snapshot = monitor.sample(includeDiagnosticsKeys: includeDiag)
                Task { @MainActor [weak self] in
                    self?.handleSampledThermal(snapshot, forceBLE: false)
                }
            }
            timer.resume()
            controlTimer = timer

        case let .backgroundManualSafetyOnly(intervalSeconds, leewayMs):
            let timer = DispatchSource.makeTimerSource(flags: [], queue: controlQueue)
            timer.schedule(
                deadline: .now() + intervalSeconds,
                repeating: intervalSeconds,
                leeway: .milliseconds(leewayMs)
            )
            timer.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleBackgroundManualSafetyTick()
                }
            }
            timer.resume()
            controlTimer = timer
        }
    }

    private func scheduleImmediateThermalTick(forceBLE: Bool) {
        guard !isSystemSleeping else { return }
        if forceBLE {
            pendingImmediateForceBLE = true
        }
        guard !isImmediateSampleInFlight else { return }
        isImmediateSampleInFlight = true

        let monitor = self.thermalMonitor
        let diagFlag = self.includeDiagnosticsKeysFlag
        controlQueue.async { [weak self] in
            let includeDiag = diagFlag.get()
            let snapshot = monitor.sample(includeDiagnosticsKeys: includeDiag)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let shouldForce = self.pendingImmediateForceBLE
                self.pendingImmediateForceBLE = false
                self.isImmediateSampleInFlight = false
                self.handleSampledThermal(snapshot, forceBLE: shouldForce)
            }
        }
    }

    private func handleSampledThermal(_ snapshot: ThermalSnapshot, forceBLE: Bool) {
        guard !isSystemSleeping else { return }
        cachedLatestThermal = snapshot
        if isAnyUIVisible {
            latestThermal = snapshot
        }
        stepControl(
            socEmaC: snapshot.activeMetricEmaC,
            now: snapshot.timestamp,
            forceBLE: forceBLE,
            recordHistory: true
        )
    }

    private func handleBackgroundManualSafetyTick() {
        guard !isSystemSleeping else { return }
        guard bleManager.connectionState == .ready,
              !bleManager.isYieldedToPhone,
              isPowerEnabled,
              activeControlStyle == .manual,
              antiCondensationEnabled
        else { return }
        stepControlWithoutSMC(forceBLE: false)
    }

    private func handleColdPlateTempChanged() {
        guard !isSystemSleeping else { return }
        guard !isAnyUIVisible else { return }
        guard bleManager.connectionState == .ready,
              !bleManager.isYieldedToPhone,
              isPowerEnabled,
              activeControlStyle == .manual,
              antiCondensationEnabled
        else { return }
        stepControlWithoutSMC(forceBLE: false)
    }

    private func syncControllerModeAndTick() {
        guard !isBootstrapping else { return }
        controller.setMode(activeControlMode)
        tickControlLoop(forceBLE: true)
    }

    func tickControlLoop(forceBLE: Bool = false) {
        guard !isSystemSleeping else { return }
        if let existing = cachedLatestThermal, existing.metricMode == curveConfig.metricMode {
            stepControl(
                socEmaC: existing.activeMetricEmaC,
                now: Date(),
                forceBLE: forceBLE,
                recordHistory: false
            )
        } else if !isPowerEnabled || activeControlStyle != .auto {
            stepControlWithoutSMC(forceBLE: forceBLE)
            if isAnyUIVisible {
                scheduleImmediateThermalTick(forceBLE: false)
            }
        } else {
            scheduleImmediateThermalTick(forceBLE: forceBLE)
        }
    }

    private func stepControlWithoutSMC(forceBLE: Bool) {
        guard !isSystemSleeping else { return }
        let fallbackSoc = cachedLatestThermal?.activeMetricEmaC ?? 50.0
        stepControl(
            socEmaC: fallbackSoc,
            now: Date(),
            forceBLE: forceBLE,
            recordHistory: false
        )
    }

    private func stepControl(
        socEmaC: Double,
        now: Date,
        forceBLE: Bool,
        recordHistory: Bool
    ) {
        if isPowerEnabled && activeControlStyle == .manual {
            let effectiveManualMode = activeControlMode
            if controller.mode != effectiveManualMode {
                controller.setMode(effectiveManualMode)
            }
        }

        let telemetry = bleManager.telemetry
        let plateTempC = telemetry.coldPlateC.map(Double.init)
        let subcoolingAlertActive = (telemetry.activeAlert?.type == .subcooling)

        let input = ControllerInput(
            socEmaC: socEmaC,
            plateTempC: plateTempC,
            currentWatts: telemetry.watts,
            fanLimit: telemetry.fanLimit,
            allowDiablo: nil,
            subcoolingAlertActive: subcoolingAlertActive,
            antiCondensationEnabled: antiCondensationEnabled,
            idleBehavior: idleBehavior,
            preset: activeHumidityPreset,
            dewPointConfig: dewPointConfig,
            manualFloorOverrideC: activeManualFloorOverride
        )

        let output = controller.step(input: input, now: now)
        cachedLatestOutput = output
        if isAnyUIVisible {
            latestOutput = output
        }
        syncMenuBarSymbol(output: output)

        if recordHistory {
            let point = TelemetryHistoryPoint(
                timestamp: now,
                macTempC: socEmaC,
                plateTempC: plateTempC,
                floorTempC: output.dewPointEvaluation.effectiveFloorC,
                watts: telemetry.watts,
                rpm: telemetry.fanRPM
            )
            appendHistoryPoint(point)
        }

        persistDeviceVersionsIfNeeded(telemetry: telemetry)

        guard bleManager.connectionState == .ready else { return }
        guard !bleManager.isRunningGear0Probe else { return }

        if output.isUserPaused {
            return
        }

        if !output.targetPowerOn {
            if antiCondensationEnabled && output.dewPointEvaluation.zone == .trip {
                bleManager.emergencyTurnOff()
            } else {
                bleManager.applyCoolingCommand(
                    powerOn: false,
                    gear: nil,
                    diablo: false,
                    firmwareAI: false,
                    force: forceBLE
                )
            }
        } else {
            let gear = output.targetGear.map { CoolerGear.clamped(gearNumber: $0) }
            bleManager.applyCoolingCommand(
                powerOn: true,
                gear: gear,
                diablo: output.targetDiablo,
                firmwareAI: output.targetFirmwareAI,
                force: forceBLE
            )
        }
    }

    private func appendHistoryPoint(_ point: TelemetryHistoryPoint) {
        if let last = historyBuffer.last, point.timestamp.timeIntervalSince(last.timestamp) < 1.5 {
            historyBuffer[historyBuffer.count - 1] = point
        } else {
            historyBuffer.append(point)
            if historyBuffer.count > Self.maxHistorySamples {
                historyBuffer.removeFirst(historyBuffer.count - Self.maxHistorySamples)
            }
        }
        if isMainWindowOpen {
            telemetryHistory = historyBuffer
        }
    }

    // MARK: Persistence & Color Helpers

    private func persistCodable<T: Encodable>(_ value: T, forKey key: String) {
        do {
            let data = try JSONEncoder().encode(value)
            userDefaults.set(data, forKey: key)
        } catch {
            Self.persistenceLogger.error("Failed to encode preference '\(key, privacy: .public)': \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func loadCodable<T: Decodable>(
        _ type: T.Type,
        from defaults: UserDefaults,
        forKey key: String
    ) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            persistenceLogger.error("Failed to decode preference '\(key, privacy: .public)': \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func extractRGBBytes(from color: Color) -> (r: UInt8, g: UInt8, b: UInt8) {
        let nsColor = NSColor(color)
        guard let srgb = nsColor.usingColorSpace(.sRGB) else {
            return (0, 185, 255)
        }
        let r = UInt8(min(max(Int((srgb.redComponent * 255.0).rounded()), 0), 255))
        let g = UInt8(min(max(Int((srgb.greenComponent * 255.0).rounded()), 0), 255))
        let b = UInt8(min(max(Int((srgb.blueComponent * 255.0).rounded()), 0), 255))
        return (r, g, b)
    }
}
