import Combine
import CoreBluetooth
import Foundation

// MARK: - Connection State & Diagnostics Models

/// High-level BLE connection lifecycle state published to the UI.
public enum BLEConnectionState: Equatable, Sendable {
    case bluetoothUnavailable(reason: String)
    case disconnected
    case scanning
    case connecting
    case discovering
    case ready
    case yieldedToPhone
    case sleeping

    public var isConnected: Bool {
        self == .ready
    }

    public var displayTitle: String {
        switch self {
        case .bluetoothUnavailable: return "蓝牙不可用"
        case .disconnected: return "未连接"
        case .scanning: return "扫描中"
        case .connecting: return "连接中"
        case .discovering: return "初始化中"
        case .ready: return "已连接"
        case .yieldedToPhone: return "已让出给手机"
        case .sleeping: return "系统休眠中"
        }
    }
}

/// Direction / severity tag for the live BLE diagnostics ring buffer.
public enum BLELogDirection: String, Equatable, Sendable {
    case tx = "TX"
    case rx = "RX"
    case notify = "NTF"
    case info = "INFO"
    case warn = "WARN"
    case error = "ERR"
}

/// Single entry in `CoolerBLEManager.eventLog` (ring buffer for DiagnosticsView).
public struct BLELogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let direction: BLELogDirection
    public let characteristic: String?
    public let hexPayload: String?
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: BLELogDirection,
        characteristic: String? = nil,
        hexPayload: String? = nil,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.characteristic = characteristic
        self.hexPayload = hexPayload
        self.message = message
    }
}

/// Aggregated live telemetry and raw GATT readbacks for RedMagic Cooler 8 Pro.
public struct CoolerTelemetry: Equatable, Sendable {
    /// Cold-plate temperature in °C (`Int8(raw) - 6`), from `0x1014` or `0x1015[0x04]`.
    public var coldPlateC: Int?
    /// Live fan speed in RPM (`uint16` Big-Endian), from `0x1019`, `0x101C`, or `0x1015[0x08]`.
    public var fanRPM: Int?
    /// Live cooling power draw in Watts (`0..50` W), from `0x101A`, `0x101D`, or `0x1015[0x09]`.
    public var watts: Int?
    /// PD power fan limit (`0..8`) from `0x1015[0x07]`; `< 8` means charger < 45W and disables Diablo mode.
    public var fanLimit: Int
    /// Authoritative hardware stopped flag driven by `0x1015[0x05] == 0x7F` (`05 7F 00 00`).
    public var isHardwareStopped: Bool
    /// True when firmware AI Auto-Temp (`0x1018=0x01`) is active (`0x1015[0x05] == 0x80` or `0x81`, verified live on `V8.4.7`).
    public var isFirmwareAIActive: Bool
    /// Firmware / Software version string from `0x2A28` (e.g. `"V8.4.7"`).
    public var firmwareVersion: String?
    /// Hardware revision string from `0x2A26` (e.g. `"FV1B.3.6.8"`).
    public var hardwareVersion: String?
    /// Decoded `0x101F` hardware overheat/subcooling protection configuration.
    public var protectionConfig: ProtectionConfig?
    /// Most recent unacknowledged hardware temperature protection alert from `0x1015[0x0A]`.
    public var activeAlert: TemperatureWarningAlert?
    /// Last observed `0x1018` AI Auto-Temp flag (diagnostic only; never echoed back).
    public var aiAutoTempEnabled: Bool?
    /// Last observed `0x1017` Diablo overclock flag (diagnostic only; never echoed back).
    public var diabloModeEnabled: Bool?
    /// Last observed `0x1013` RGB mode.
    public var currentRGB: CoolerRGBMode?
    /// Raw GATT readbacks keyed by uppercase short UUID (e.g. `"1011"`, `"1012"`, `"101F"`, `"2A28"`).
    public var lastRawReadbacks: [String: Data]
    /// Timestamp of most recent telemetry update.
    public var lastUpdated: Date?

    /// True if the connected USB-PD adapter permits full 37W Diablo mode (`fanLimit >= 8`, >= 45W PD).
    public var supportsDiabloByPD: Bool {
        fanLimit >= RedMagic8ProProtocol.minDiabloFanLimit
    }

    public init(
        coldPlateC: Int? = nil,
        fanRPM: Int? = nil,
        watts: Int? = nil,
        fanLimit: Int = 8,
        isHardwareStopped: Bool = false,
        isFirmwareAIActive: Bool = false,
        firmwareVersion: String? = nil,
        hardwareVersion: String? = nil,
        protectionConfig: ProtectionConfig? = nil,
        activeAlert: TemperatureWarningAlert? = nil,
        aiAutoTempEnabled: Bool? = nil,
        diabloModeEnabled: Bool? = nil,
        currentRGB: CoolerRGBMode? = nil,
        lastRawReadbacks: [String: Data] = [:],
        lastUpdated: Date? = nil
    ) {
        self.coldPlateC = coldPlateC
        self.fanRPM = fanRPM
        self.watts = watts
        self.fanLimit = fanLimit
        self.isHardwareStopped = isHardwareStopped
        self.isFirmwareAIActive = isFirmwareAIActive
        self.firmwareVersion = firmwareVersion
        self.hardwareVersion = hardwareVersion
        self.protectionConfig = protectionConfig
        self.activeAlert = activeAlert
        self.aiAutoTempEnabled = aiAutoTempEnabled
        self.diabloModeEnabled = diabloModeEnabled
        self.currentRGB = currentRGB
        self.lastRawReadbacks = lastRawReadbacks
        self.lastUpdated = lastUpdated
    }
}

internal enum TelemetryChangeKind: Equatable {
    case none
    case numericOnly
    case discrete
}

internal extension CoolerTelemetry {
    /// Classifies differences from `previous`, ignoring heartbeat-only `lastUpdated` changes.
    func diff(from previous: CoolerTelemetry) -> TelemetryChangeKind {
        if fanLimit != previous.fanLimit
            || isHardwareStopped != previous.isHardwareStopped
            || isFirmwareAIActive != previous.isFirmwareAIActive
            || firmwareVersion != previous.firmwareVersion
            || hardwareVersion != previous.hardwareVersion
            || protectionConfig != previous.protectionConfig
            || activeAlert != previous.activeAlert
            || aiAutoTempEnabled != previous.aiAutoTempEnabled
            || diabloModeEnabled != previous.diabloModeEnabled
            || currentRGB != previous.currentRGB
            || lastRawReadbacks != previous.lastRawReadbacks
        {
            return .discrete
        }

        if coldPlateC != previous.coldPlateC
            || fanRPM != previous.fanRPM
            || watts != previous.watts
        {
            return .numericOnly
        }

        return .none
    }
}

/// Sendable box for forwarding CoreBluetooth Obj-C objects from the serial BLE queue onto `@MainActor`.
private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

/// Thread-safe bridge state shared between `bleQueue` callbacks and `@MainActor` control logic.
internal final class BLEQueueBridgeState: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlightReadUUID: CBUUID?
    private var diagnosticsCaptureEnabled = false
    private var isRunningGear0Probe = false
    private var expectingTerminationOffAck = false
    private var terminationOffWriteAcked = false

    private var lastColdPlateC: Int?
    private var lastFanRPM: Int?
    private var lastWatts: Int?
    private var lastFanLimit: Int?
    private var lastOutputLoad: OutputLoadState?
    private var lastRGB: CoolerRGBMode?

    func setInFlightReadUUID(_ uuid: CBUUID?) {
        lock.lock()
        inFlightReadUUID = uuid
        lock.unlock()
    }

    func setDiagnosticsCaptureEnabled(_ enabled: Bool) {
        lock.lock()
        diagnosticsCaptureEnabled = enabled
        lock.unlock()
    }

    func setRunningGear0Probe(_ running: Bool) {
        lock.lock()
        isRunningGear0Probe = running
        lock.unlock()
    }

    func beginTerminationOffWait() {
        lock.lock()
        expectingTerminationOffAck = true
        terminationOffWriteAcked = false
        lock.unlock()
    }

    func endTerminationOffWait() {
        lock.lock()
        expectingTerminationOffAck = false
        lock.unlock()
    }

    func isTerminationOffWriteAcked() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminationOffWriteAcked
    }

    func markPowerWriteAckedIfExpecting() {
        lock.lock()
        if expectingTerminationOffAck {
            terminationOffWriteAcked = true
        }
        lock.unlock()
    }

    func resetSession() {
        lock.lock()
        inFlightReadUUID = nil
        lastColdPlateC = nil
        lastFanRPM = nil
        lastWatts = nil
        lastFanLimit = nil
        lastOutputLoad = nil
        lastRGB = nil
        lock.unlock()
    }

    func clearOutputLoadCache() {
        lock.lock()
        lastOutputLoad = nil
        lock.unlock()
    }

    func clearRGBCache() {
        lock.lock()
        lastRGB = nil
        lock.unlock()
    }

    /// Filters unchanged high-frequency notify frames directly on `bleQueue` to avoid MainActor wakeups,
    /// while always keeping the cached `last*` values up to date even when forwarding is forced
    /// (diagnostics capture, Gear 0 probe, or in-flight GATT read).
    func shouldForwardValueUpdate(uuid: CBUUID, data: Data?, errorDesc: String?) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let forceForward = (errorDesc != nil || inFlightReadUUID == uuid || diagnosticsCaptureEnabled || isRunningGear0Probe)
        guard errorDesc == nil, let data, !data.isEmpty else {
            return forceForward
        }

        let didChange: Bool
        switch uuid {
        case RedMagic8ProUUID.statusNotify:
            guard let frame = RedMagic8ProProtocol.decodeStatusFrame(data) else {
                return forceForward
            }
            switch frame {
            case let .coldPlateTemp(celsius, _):
                didChange = (lastColdPlateC != celsius)
                lastColdPlateC = celsius

            case let .outputLoad(state, _):
                didChange = (lastOutputLoad != state)
                lastOutputLoad = state
                if state.isStopped {
                    lastFanRPM = 0
                }

            case let .fanLimit(maxGear):
                let clamped = max(0, min(maxGear, 8))
                didChange = (lastFanLimit != clamped)
                lastFanLimit = clamped

            case let .fanRPM(rpm):
                didChange = (lastFanRPM != rpm)
                lastFanRPM = rpm

            case let .watts(watts):
                didChange = (lastWatts != watts)
                lastWatts = watts

            case let .rgbLighting(_, mode):
                if let mode {
                    didChange = (lastRGB != mode)
                    lastRGB = mode
                } else {
                    didChange = false
                }

            case .temperatureWarning:
                didChange = true

            case .powerState, .coolingGear, .unknown:
                didChange = false
            }

        case RedMagic8ProUUID.fanRPMNotify:
            guard let rpm = RedMagic8ProProtocol.decodeFanRPM(data) else { return forceForward }
            didChange = (lastFanRPM != rpm)
            lastFanRPM = rpm

        case RedMagic8ProUUID.fanRPMRead:
            if let rpm = RedMagic8ProProtocol.decodeFanRPM(data) {
                lastFanRPM = rpm
            }
            didChange = true

        case RedMagic8ProUUID.wattsNotify:
            guard let watts = RedMagic8ProProtocol.decodeWatts(data) else { return forceForward }
            didChange = (lastWatts != watts)
            lastWatts = watts

        case RedMagic8ProUUID.wattsRead:
            if let watts = RedMagic8ProProtocol.decodeWatts(data) {
                lastWatts = watts
            }
            didChange = true

        case RedMagic8ProUUID.coldPlateTemp:
            if let tempC = RedMagic8ProProtocol.decodeColdPlateTemp(data) {
                lastColdPlateC = tempC
            }
            didChange = true

        case RedMagic8ProUUID.rgbLighting:
            if let rgb = CoolerRGBMode.decode(data) {
                lastRGB = rgb
            }
            didChange = true

        default:
            didChange = true
        }

        return forceForward || didChange
    }
}

/// Outcome of the guarded 5-second Gear 0 (`0x28`) firmware bench probe.
public struct Gear0ProbeResult: Equatable, Sendable {
    public let firmwareVersion: String?
    public let peakWatts: Int
    public let peakRPM: Int
    public let triggeredOverdriveProtection: Bool
    public let revertedToSafeGear1: Bool
    public let summary: String

    public init(
        firmwareVersion: String?,
        peakWatts: Int,
        peakRPM: Int,
        triggeredOverdriveProtection: Bool,
        revertedToSafeGear1: Bool,
        summary: String
    ) {
        self.firmwareVersion = firmwareVersion
        self.peakWatts = peakWatts
        self.peakRPM = peakRPM
        self.triggeredOverdriveProtection = triggeredOverdriveProtection
        self.revertedToSafeGear1 = revertedToSafeGear1
        self.summary = summary
    }
}

// MARK: - CoolerBLEManager

/// CoreBluetooth central manager for RedMagic Cooler 8 Pro (`PA1256` / `RM Magcooler 8pro`).
///
/// Key safety & firmware-quirk guarantees:
/// 1. Strict FIFO serialized GATT queue (Write With Response, 20 ms default pacing, 200 ms spacing after `0x1011`/`0x1017`/`0x1018`).
/// 2. `readBackReflectsState = false` — initial GATT readbacks (`0x1011=02`, `0x1012=00`) are NEVER echoed back to hardware.
/// 3. Manual cooling writes are clamped to `0x28...0x50` (`CoolerGear.gear0...gear8`) and always ensure `0x1018 = 0x00` (AI OFF) and `0x1017 = 0x00` (Diablo OFF).
/// 4. Unexpected `0x1015` `05 7F` hardware button stops invoke `onUnexpectedHardwareStop` instead of being silently overwritten.
/// 5. Telink OTA services (`...1912`, `...1910`) and `"PPlusOTA"` advertisements are strictly ignored.
@MainActor
public final class CoolerBLEManager: NSObject, ObservableObject {
    // MARK: Published State

    @Published public private(set) var connectionState: BLEConnectionState = .disconnected
    @Published public private(set) var discoveredName: String?
    @Published public private(set) var rssi: Int?
    @Published public private(set) var telemetry: CoolerTelemetry = CoolerTelemetry()
    @Published public private(set) var eventLog: [BLELogEntry] = []
    @Published public private(set) var isYieldedToPhone: Bool = false
    @Published public private(set) var isRunningGear0Probe: Bool = false {
        didSet {
            bridgeState.setRunningGear0Probe(isRunningGear0Probe)
        }
    }
    @Published public private(set) var lastGear0ProbeResult: Gear0ProbeResult?
    @Published public private(set) var discoveredCoolers: [DiscoveredCooler] = []
    @Published public private(set) var activePeripheralID: UUID?
    @Published public private(set) var isDiscoveryScanning: Bool = false

    // MARK: Callbacks

    /// Fired when `0x1015` emits `05 7F` (`hardwareStopped`) while host commanded cooling ON (physical button press or firmware shutdown).
    public var onUnexpectedHardwareStop: (() -> Void)?

    /// Fired when a new (deduplicated) `0x1015[0x0A]` overheat or subcooling protection alert arrives.
    public var onProtectionAlert: ((TemperatureWarningAlert) -> Void)?

    /// Fired once CCCD subscriptions and initial characteristic discovery complete and the cooler is ready for control commands.
    public var onReady: (() -> Void)?

    /// Fired on `@MainActor` whenever published cold-plate temperature (`coldPlateC`) actually changes.
    public var onColdPlateTempChanged: ((Double) -> Void)?

    /// Readback trap immunity flag: initial `0x1011`/`0x1012` readbacks do not reflect true idle state on 8 Pro (`V8.4.7` / `FV1B.3.6.8`).
    public let readBackReflectsState: Bool = false

    // MARK: Private Configuration

    private static let savedPeripheralUUIDKey = "io.github.ximmmi.macool.lastPeripheralUUID"
    private static let maxEventLogEntries = 200
    private static let defaultInterOpDelayMs = 20
    private static let modeSwitchSpacingMs = 200
    private static let gattOpTimeoutSeconds: TimeInterval = 2.5
    private static let reconnectBackoffSchedule: [TimeInterval] = [1.0, 2.0, 5.0, 10.0]
    internal static let numericTelemetryCoalesceInterval: TimeInterval = 1.0
    private static let diagnosticsLogCoalesceInterval: TimeInterval = 0.5
    internal static let scanWindowDurationSeconds: TimeInterval = 7.0
    internal static let firstAttemptUnfilteredFallbackSeconds: TimeInterval = 3.0
    internal static let scanBackoffSchedule: [TimeInterval] = [10.0, 30.0, 60.0, 120.0]
    internal static let discoveryAutoStopSeconds: TimeInterval = 30.0

    private let userDefaults: UserDefaults
    private let bleQueue = DispatchQueue(label: "io.github.ximmmi.macool.ble", qos: .utility)
    private nonisolated let bridgeState = BLEQueueBridgeState()
    private var centralManager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristicsByUUID: [CBUUID: CBCharacteristic] = [:]
    private var discoveredControlService = false
    private var discoveredDeviceInfoService = false
    private var hasQueuedInitSequence = false

    // MARK: Telemetry Coalescing & Decoupled Event Log Buffer

    private struct BufferedLogEntry {
        let id: UUID
        let timestamp: Date
        let direction: BLELogDirection
        let characteristic: String?
        let rawPayload: Data?
        let preformattedHex: String?
        let message: String
        private var materializedEntry: BLELogEntry?

        init(
            id: UUID = UUID(),
            timestamp: Date = Date(),
            direction: BLELogDirection,
            characteristic: String? = nil,
            rawPayload: Data? = nil,
            preformattedHex: String? = nil,
            message: String
        ) {
            self.id = id
            self.timestamp = timestamp
            self.direction = direction
            self.characteristic = characteristic
            self.rawPayload = rawPayload
            self.preformattedHex = preformattedHex
            self.message = message
            self.materializedEntry = nil
        }

        mutating func materialize() -> BLELogEntry {
            if let materializedEntry {
                return materializedEntry
            }
            let hex = preformattedHex ?? rawPayload.map { RedMagic8ProProtocol.hexString($0) }
            let entry = BLELogEntry(
                id: id,
                timestamp: timestamp,
                direction: direction,
                characteristic: characteristic,
                hexPayload: hex,
                message: message
            )
            materializedEntry = entry
            return entry
        }
    }

    private var pendingTelemetry: CoolerTelemetry = CoolerTelemetry()
    private var lastNumericTelemetryPublishAt: Date?
    private var telemetryFlushWorkItem: DispatchWorkItem?

    private var bufferedEventLog: [BufferedLogEntry] = []
    private var isDiagnosticsCaptureEnabled = false
    private var eventLogDirty = false
    private var eventLogFlushWorkItem: DispatchWorkItem?

    // MARK: Host-Side Commanded State (Deduplication & Button Detection)

    private var lastCommandedPowerOn: Bool?
    private var lastCommandedGear: CoolerGear?
    private var lastCommandedDiablo: Bool?
    private var lastCommandedFirmwareAI: Bool?
    private var hasDisabledAIAutoTempThisSession = false
    private var expectingHardwareStopUntil: Date?
    private var lastHandledAlertEventId: UInt8?

    // MARK: Reconnect & Lifecycle State

    private var isSystemSleeping = false
    private var pendingWakeReconnect = false
    private var reconnectAttempt = 0
    private var scanBackoffIndex = 0
    private var reconnectWorkItem: DispatchWorkItem?
    private var directConnectTimeoutWorkItem: DispatchWorkItem?
    private var scanWindowWorkItem: DispatchWorkItem?
    private var scanUnfilteredStopWorkItem: DispatchWorkItem?
    private var wakeReconnectWorkItem: DispatchWorkItem?
    private var ignoredDisconnectPeripheralIDs: Set<UUID> = []

    // MARK: Multi-Device Discovery State

    private var discoveredPeripheralsByID: [UUID: CBPeripheral] = [:]
    private var isBrowseDiscoveryMode = false
    private var discoveryFallbackWorkItem: DispatchWorkItem?
    private var discoveryAutoStopWorkItem: DispatchWorkItem?
    private var targetAutoConnectPeripheralID: UUID?
    private var suppressAutoReconnectOnDisconnect = false

    // MARK: Guarded Gear 0 Probe State

    private var gear0ProbePeakWatts = 0
    private var gear0ProbePeakRPM = 0
    private var gear0ProbeFinishWorkItem: DispatchWorkItem?
    private var gear0ProbePollTimer: Timer?
    private var gear0ProbeCompletion: (@MainActor (Gear0ProbeResult) -> Void)?

    // MARK: FIFO Serialized GATT Queue

    private enum GATTOpTag: Equatable {
        case initSequence
        case coolingControl
        case rgb
        case diagnosticRead
        case protection
        case emergencyOff
        case benchProbe
    }

    private enum GATTOpKind {
        case read(CBCharacteristic)
        case write(CBCharacteristic, Data, postDelayMs: Int)
        case setNotify(CBCharacteristic, Bool)

        var characteristic: CBCharacteristic {
            switch self {
            case let .read(c), let .write(c, _, _), let .setNotify(c, _):
                return c
            }
        }
    }

    private struct GATTOperation {
        let id = UUID()
        let tag: GATTOpTag
        let kind: GATTOpKind
        let onComplete: (@MainActor (Bool) -> Void)?
    }

    private var opQueue: [GATTOperation] = []
    private var inFlightOp: GATTOperation?
    private var opTimeoutWorkItem: DispatchWorkItem?
    private var nextOpDelayWorkItem: DispatchWorkItem?

    // MARK: Initialization

    /// Creates a `CoolerBLEManager`. Pass `startCentralManager: false` only in unit tests that do not touch CoreBluetooth hardware.
    public init(userDefaults: UserDefaults = .standard, startCentralManager: Bool = true) {
        self.userDefaults = userDefaults
        super.init()
        if startCentralManager {
            self.centralManager = CBCentralManager(
                delegate: self,
                queue: bleQueue,
                options: [CBCentralManagerOptionShowPowerAlertKey: true]
            )
        }
    }

    // MARK: Public Connection Lifecycle Controls

    /// Starts connecting to a previously saved 8 Pro peripheral or bounded duty-cycled scanning for `RM Magcooler 8pro` (`0x4A41` / `0x08CA`).
    public func startScanOrReconnect() {
        guard !isYieldedToPhone else {
            appendLog(.info, message: "当前已让出给手机，忽略自动扫描请求")
            return
        }
        guard !isSystemSleeping else {
            appendLog(.info, message: "系统休眠中，暂不扫描")
            return
        }
        suppressAutoReconnectOnDisconnect = false
        guard let central = centralManager else { return }

        guard central.state == .poweredOn else {
            updateStateForBluetoothStatus(central.state)
            return
        }

        if let p = peripheral, p.state == .connected || p.state == .connecting {
            return
        }

        cancelReconnectTimers()

        // 1. Fast path: try saved peripheral UUID first
        if let savedIDString = userDefaults.string(forKey: Self.savedPeripheralUUIDKey),
           let savedUUID = UUID(uuidString: savedIDString),
           let known = central.retrievePeripherals(withIdentifiers: [savedUUID]).first
        {
            appendLog(.info, message: "尝试直连已记忆的 8 Pro 外设 (\(savedUUID.uuidString.prefix(8))…)")
            connectToPeripheral(known, nameHint: known.name)
            // Cancel pending direct connect and fall back to bounded scan if direct connect stalls > 4s
            let fallback = DispatchWorkItem { [weak self] in
                guard let self, let central = self.centralManager else { return }
                if self.connectionState == .connecting {
                    self.appendLog(.warn, message: "直连记忆外设超时，取消挂起连接并切换至 BLE 窗口扫描")
                    if let pending = self.peripheral {
                        self.ignoredDisconnectPeripheralIDs.insert(pending.identifier)
                        if pending.state == .connecting || pending.state == .connected {
                            central.cancelPeripheralConnection(pending)
                        }
                    }
                    self.peripheral = nil
                    self.activePeripheralID = nil
                    self.beginScanning()
                }
            }
            directConnectTimeoutWorkItem = fallback
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: fallback)
            return
        }

        // 2. Bounded scan path
        beginScanning()
    }

    /// Forces an immediate fresh scan/reconnect attempt (resets exponential backoff).
    public func reconnectNow() {
        isYieldedToPhone = false
        suppressAutoReconnectOnDisconnect = false
        targetAutoConnectPeripheralID = nil
        reconnectAttempt = 0
        scanBackoffIndex = 0
        cancelReconnectTimers()
        if let central = centralManager, let p = peripheral, p.state != .disconnected {
            ignoredDisconnectPeripheralIDs.insert(p.identifier)
            central.cancelPeripheralConnection(p)
        }
        resetPeripheralSessionState()
        startScanOrReconnect()
    }

    /// Resets bounded scan/reconnect exponential backoff to attempt 0 and immediately triggers a reconnect/scan
    /// if currently disconnected, not yielded, not sleeping, Bluetooth is poweredOn, and a target or saved device exists.
    public func resetReconnectBackoffAndRetryIfNeeded() {
        reconnectAttempt = 0
        scanBackoffIndex = 0

        guard !isYieldedToPhone, !isSystemSleeping else { return }
        guard !suppressAutoReconnectOnDisconnect else { return }
        guard connectionState == .disconnected else { return }
        guard let central = centralManager, central.state == .poweredOn else { return }

        let hasSavedDevice = userDefaults.string(forKey: Self.savedPeripheralUUIDKey)
            .flatMap(UUID.init(uuidString:)) != nil
        guard targetAutoConnectPeripheralID != nil || hasSavedDevice else { return }

        cancelReconnectTimers()
        startScanOrReconnect()
    }

    // MARK: Public Multi-Device Discovery & Management Controls

    /// Starts an interactive nearby RedMagic cooler discovery scan (e.g. inside `AddCoolerSheet`),
    /// populating `discoveredCoolers` with live RSSI and passive advertising telemetry WITHOUT hijacking the active connection.
    /// Automatically stops after 30 seconds to prevent unbounded radio drain.
    public func startDiscoveryScan() {
        guard !isSystemSleeping else {
            appendLog(.info, message: "系统休眠中，暂不启动设备发现扫描")
            return
        }
        isBrowseDiscoveryMode = true
        isDiscoveryScanning = true
        discoveredCoolers.removeAll()
        discoveryFallbackWorkItem?.cancel()
        discoveryFallbackWorkItem = nil
        scheduleDiscoveryAutoStopTimer()

        guard let central = centralManager else { return }
        guard central.state == .poweredOn else {
            updateStateForBluetoothStatus(central.state)
            return
        }

        beginDiscoveryScanOnPoweredCentral(central)
    }

    /// Stops interactive nearby discovery scanning started by `startDiscoveryScan()` and releases cached discovery peripherals.
    public func stopDiscoveryScan() {
        let wasScanning = isBrowseDiscoveryMode || isDiscoveryScanning
        isBrowseDiscoveryMode = false
        isDiscoveryScanning = false
        discoveryFallbackWorkItem?.cancel()
        discoveryFallbackWorkItem = nil
        discoveryAutoStopWorkItem?.cancel()
        discoveryAutoStopWorkItem = nil
        discoveredPeripheralsByID.removeAll()

        if connectionState != .scanning {
            centralManager?.stopScan()
        }
        if wasScanning {
            appendLog(.info, message: "已停止添加散热器发现扫描")
        }
    }

    /// Connects explicitly to a discovered or saved RedMagic cooler by CoreBluetooth `peripheralID`.
    public func connect(to peripheralID: UUID) {
        // Capture cached peripheral and name hint before `stopDiscoveryScan()` clears `discoveredPeripheralsByID`.
        let discoveredEntry = discoveredCoolers.first(where: { $0.id == peripheralID })
        let cachedPeripheral = discoveredPeripheralsByID[peripheralID]

        // If the discovered device is known to be an unsupported upcoming model, log clearly and do not connect.
        if let discoveredEntry, !discoveredEntry.model.isSupported {
            appendLog(.warn, message: "\(discoveredEntry.model.displayName) 当前仅预留型号架构，暂不支持 BLE 控制连接")
            return
        }

        stopDiscoveryScan()
        isYieldedToPhone = false
        suppressAutoReconnectOnDisconnect = false
        reconnectAttempt = 0
        scanBackoffIndex = 0
        cancelReconnectTimers()

        userDefaults.set(peripheralID.uuidString, forKey: Self.savedPeripheralUUIDKey)
        targetAutoConnectPeripheralID = peripheralID

        guard let central = centralManager else { return }
        guard central.state == .poweredOn else {
            updateStateForBluetoothStatus(central.state)
            return
        }

        // Already connected to the requested peripheral
        if let current = peripheral, current.identifier == peripheralID,
           current.state == .connected || current.state == .connecting
        {
            activePeripheralID = peripheralID
            return
        }

        // Switching away from a different connected peripheral
        if let current = peripheral, current.identifier != peripheralID {
            let oldPeripheral = current
            ignoredDisconnectPeripheralIDs.insert(oldPeripheral.identifier)
            resetPeripheralSessionState()
            central.cancelPeripheralConnection(oldPeripheral)
        }

        let nameHint = discoveredEntry?.bleName
        if let cachedPeripheral {
            connectToPeripheral(cachedPeripheral, nameHint: nameHint ?? cachedPeripheral.name)
            return
        }
        if let retrieved = central.retrievePeripherals(withIdentifiers: [peripheralID]).first {
            connectToPeripheral(retrieved, nameHint: nameHint ?? retrieved.name)
            return
        }

        appendLog(.info, message: "外设 \(peripheralID.uuidString.prefix(8))… 未在系统缓存中，开始 BLE 扫描定位")
        beginScanning()
    }

    /// Disconnects the currently active cooler cleanly without starting an auto-reconnect loop.
    public func disconnectCurrentDevice() {
        appendLog(.info, message: "主动断开当前散热器连接")
        suppressAutoReconnectOnDisconnect = true
        targetAutoConnectPeripheralID = nil
        abortGear0ProbeIfNeeded(reason: "已手动断开设备连接")
        cancelReconnectTimers()
        if !isBrowseDiscoveryMode {
            centralManager?.stopScan()
        }
        if let central = centralManager, let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        resetPeripheralSessionState()
        connectionState = isYieldedToPhone ? .yieldedToPhone : .disconnected
    }

    /// Forgets a saved/discovered peripheral ID (clearing persisted last-connected UUID and disconnecting if active).
    public func forgetPeripheral(id: UUID) {
        discoveredPeripheralsByID.removeValue(forKey: id)
        discoveredCoolers.removeAll { $0.id == id }

        if userDefaults.string(forKey: Self.savedPeripheralUUIDKey) == id.uuidString {
            userDefaults.removeObject(forKey: Self.savedPeripheralUUIDKey)
        }
        if targetAutoConnectPeripheralID == id {
            targetAutoConnectPeripheralID = nil
        }
        if activePeripheralID == id || peripheral?.identifier == id {
            disconnectCurrentDevice()
        }
        appendLog(.info, message: "已移除散热器外设记录 (\(id.uuidString.prefix(8))…)")
    }

    /// Disconnects and pauses auto-reconnect so the user's phone companion app can claim the single BLE peripheral slot.
    public func yieldToPhone() {
        appendLog(.info, message: "已让出蓝牙连接给手机（暂停自动重连）")
        isYieldedToPhone = true
        stopDiscoveryScan()
        abortGear0ProbeIfNeeded(reason: "已让出连接给手机")
        cancelReconnectTimers()
        centralManager?.stopScan()
        if let central = centralManager, let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        resetPeripheralSessionState()
        connectionState = .yieldedToPhone
    }

    /// Resumes macOS control after yielding to phone.
    public func resumeFromYield() {
        guard isYieldedToPhone else { return }
        appendLog(.info, message: "恢复 macOS 接管并开始搜索兼容散热器 (8 Pro)")
        isYieldedToPhone = false
        reconnectAttempt = 0
        scanBackoffIndex = 0
        connectionState = .disconnected
        startScanOrReconnect()
    }

    /// Hook for `NSWorkspace.willSleepNotification` / `willPowerOffNotification`.
    /// Immediately commands `0x1011 = 0x03` OFF (skipping soak-back) and pauses reconnect while asleep.
    public func handleSystemWillSleep() {
        appendLog(.warn, message: "收到系统休眠/关机通知，立即发送 0x1011=0x03 关闭制冷")
        isSystemSleeping = true
        pendingWakeReconnect = false
        stopDiscoveryScan()
        cancelReconnectTimers()
        centralManager?.stopScan()
        emergencyTurnOff(immediateHardwareWrite: true)
        connectionState = .sleeping
    }

    /// Hook for `NSWorkspace.didWakeNotification`.
    /// Waits for Bluetooth `.poweredOn` + 1.0s stabilization delay before reconnecting.
    public func handleSystemDidWake() {
        appendLog(.info, message: "系统已唤醒，等待蓝牙就绪后延迟 1.0s 重连")
        isSystemSleeping = false
        guard !isYieldedToPhone else {
            connectionState = .yieldedToPhone
            return
        }
        reconnectAttempt = 0
        scanBackoffIndex = 0
        if centralManager?.state == .poweredOn {
            scheduleWakeReconnectAfterDelay()
        } else {
            pendingWakeReconnect = true
        }
    }

    /// Synchronous best-effort OFF flush for `applicationWillTerminate`, pumping the main run loop briefly so the BLE write leaves the radio.
    public func flushAndTurnOffForTermination(timeout: TimeInterval = 0.6) {
        guard let p = peripheral, p.state == .connected else { return }
        bridgeState.beginTerminationOffWait()
        defer { bridgeState.endTerminationOffWait() }
        emergencyTurnOff(immediateHardwareWrite: true)

        let deadline = Date().addingTimeInterval(max(0.05, timeout))
        while !bridgeState.isTerminationOffWriteAcked() && Date() < deadline && p.state == .connected {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    // MARK: Public Safe Control Commands

    internal struct PlannedBLEWrite: Equatable {
        let uuid: CBUUID
        let data: Data
        let postDelayMs: Int
        let note: String
    }

    /// Pure command transition planner used by `applyCoolingCommand` and verified directly in `ProtocolTests`.
    /// Returns `nil` when the requested state matches the already-commanded steady state (`force == false`).
    internal func planCoolingWrites(
        powerOn: Bool,
        gear: CoolerGear?,
        diablo: Bool,
        firmwareAI: Bool,
        force: Bool
    ) -> [PlannedBLEWrite]? {
        if !powerOn {
            if !force && lastCommandedPowerOn == false && telemetry.isHardwareStopped {
                return nil
            }
            let writes: [PlannedBLEWrite] = [
                PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.aiAutoTemp,
                    data: RedMagic8ProProtocol.encodeAIAutoTemp(enabled: false),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "关闭固件 AI 温控 (0x1018=00)"
                ),
                PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.diabloMode,
                    data: RedMagic8ProProtocol.encodeDiablo(enabled: false),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "关闭破坏神超频 (0x1017=00)"
                ),
                PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.powerSwitch,
                    data: RedMagic8ProProtocol.encodePower(.off),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "关闭制冷 (0x1011=03)"
                ),
            ]
            expectingHardwareStopUntil = Date().addingTimeInterval(5.0)
            lastCommandedPowerOn = false
            lastCommandedGear = nil
            lastCommandedDiablo = false
            lastCommandedFirmwareAI = false
            hasDisabledAIAutoTempThisSession = true
            return writes
        }

        // Branch 1: Firmware AI Auto-Temp (`0x1018 = 0x01`, onboard ~15-16°C PID; 1-2W breeze when cold, fan & RGB stay ON)
        if firmwareAI {
            if !force,
               lastCommandedPowerOn == true,
               lastCommandedFirmwareAI == true,
               lastCommandedDiablo == false,
               !telemetry.isHardwareStopped
            {
                return nil
            }
            expectingHardwareStopUntil = nil
            var writes: [PlannedBLEWrite] = []
            if lastCommandedDiablo != false || telemetry.diabloModeEnabled == true || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.diabloMode,
                    data: RedMagic8ProProtocol.encodeDiablo(enabled: false),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "关闭破坏神超频 (0x1017=00)"
                ))
            }
            if lastCommandedPowerOn != true || telemetry.isHardwareStopped || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.powerSwitch,
                    data: RedMagic8ProProtocol.encodePower(.on),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "开启制冷 (0x1011=02)"
                ))
            }
            writes.append(PlannedBLEWrite(
                uuid: RedMagic8ProUUID.aiAutoTemp,
                data: RedMagic8ProProtocol.encodeAIAutoTemp(enabled: true),
                postDelayMs: Self.modeSwitchSpacingMs,
                note: "开启固件 AI 恒温 / 柔风回温 (0x1018=01)"
            ))
            lastCommandedPowerOn = true
            lastCommandedGear = nil
            lastCommandedDiablo = false
            lastCommandedFirmwareAI = true
            hasDisabledAIAutoTempThisSession = false
            return writes
        }

        // Branch 2 & 3: Diablo (37W) vs Manual 9-gear ladder (0..8 -> 0x28..0x50) respecting PD `fanLimit`
        var effectiveDiablo = diablo
        let effectiveGear: CoolerGear
        if diablo {
            if telemetry.supportsDiabloByPD {
                effectiveGear = .gear8
            } else {
                effectiveDiablo = false
                effectiveGear = CoolerGear.gear8.capped(byFanLimit: telemetry.fanLimit)
                appendLog(
                    .warn,
                    message: "PD 充电器档位上限 fanLimit=\(telemetry.fanLimit) < 8（需 ≥45W PD），已阻止 37W 破坏神超频并降级至 \(effectiveGear.displayLabel)"
                )
            }
        } else {
            effectiveGear = (gear ?? .gear0).capped(byFanLimit: telemetry.fanLimit)
        }

        if !force,
           lastCommandedPowerOn == true,
           lastCommandedFirmwareAI == false,
           lastCommandedDiablo == effectiveDiablo,
           lastCommandedGear == effectiveGear,
           !telemetry.isHardwareStopped
        {
            return nil
        }

        expectingHardwareStopUntil = nil
        var writes: [PlannedBLEWrite] = []

        // Always guarantee autonomous Firmware AI (0x1018) is OFF before manual/Diablo control
        if lastCommandedFirmwareAI != false || !hasDisabledAIAutoTempThisSession || telemetry.isFirmwareAIActive || telemetry.aiAutoTempEnabled == true || force {
            writes.append(PlannedBLEWrite(
                uuid: RedMagic8ProUUID.aiAutoTemp,
                data: RedMagic8ProProtocol.encodeAIAutoTemp(enabled: false),
                postDelayMs: Self.modeSwitchSpacingMs,
                note: "关闭固件自主 AI 温控 (0x1018=00)"
            ))
            hasDisabledAIAutoTempThisSession = true
        }

        if effectiveDiablo {
            if lastCommandedPowerOn != true || telemetry.isHardwareStopped || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.powerSwitch,
                    data: RedMagic8ProProtocol.encodePower(.on),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "开启制冷 (0x1011=02)"
                ))
            }
            if lastCommandedGear != .gear8 || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.coolingGear,
                    data: RedMagic8ProProtocol.encodeGear(.gear8),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "预置 8档 (0x1012=50)"
                ))
            }
            writes.append(PlannedBLEWrite(
                uuid: RedMagic8ProUUID.diabloMode,
                data: RedMagic8ProProtocol.encodeDiablo(enabled: true),
                postDelayMs: Self.modeSwitchSpacingMs,
                note: "开启破坏神 37W 超频 (0x1017=01)"
            ))
        } else {
            if lastCommandedDiablo != false || telemetry.diabloModeEnabled == true || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.diabloMode,
                    data: RedMagic8ProProtocol.encodeDiablo(enabled: false),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "关闭破坏神超频 (0x1017=00)"
                ))
            }
            if lastCommandedPowerOn != true || telemetry.isHardwareStopped || force {
                writes.append(PlannedBLEWrite(
                    uuid: RedMagic8ProUUID.powerSwitch,
                    data: RedMagic8ProProtocol.encodePower(.on),
                    postDelayMs: Self.modeSwitchSpacingMs,
                    note: "开启制冷 (0x1011=02)"
                ))
            }
            let safePayload = RedMagic8ProProtocol.encodeGear(effectiveGear)
            writes.append(PlannedBLEWrite(
                uuid: RedMagic8ProUUID.coolingGear,
                data: safePayload,
                postDelayMs: Self.defaultInterOpDelayMs,
                note: "设置手动 \(effectiveGear.displayLabel) (0x1012=\(RedMagic8ProProtocol.hexString(safePayload)))"
            ))
        }

        lastCommandedPowerOn = true
        lastCommandedGear = effectiveGear
        lastCommandedDiablo = effectiveDiablo
        lastCommandedFirmwareAI = false
        return writes
    }

    /// Sends a safe, mode-conflict-free cooling command to the RedMagic Cooler 8 Pro.
    ///
    /// - Parameters:
    ///   - powerOn: `true` for active cooling (`0x1011 = 0x02`), `false` for hard OFF (`0x1018=00`, `0x1017=00`, `0x1011=03`).
    ///   - gear: Target manual gear (`0...8`, hardware-verified wire bytes `0x28...0x50`). Ignored when `powerOn == false`, `firmwareAI == true`, or `diablo == true`.
    ///   - diablo: `true` for ~37W Diablo / Overclock mode (`0x1017 = 0x01`), gated by `telemetry.fanLimit >= 8`.
    ///   - firmwareAI: `true` for onboard Firmware AI (`0x1018 = 0x01`: ~15-16°C plate PID; 1-2W fan-only breeze when cold, RGB stays ON).
    ///   - force: When `false`, skips redundant identical commands so 2s control loops never spam BLE or wake a button-paused cooler.
    public func applyCoolingCommand(
        powerOn: Bool,
        gear: CoolerGear?,
        diablo: Bool,
        firmwareAI: Bool = false,
        force: Bool = false
    ) {
        guard !isRunningGear0Probe else {
            appendLog(.info, message: "正在执行 Gear 0 安全试探，暂缓常规温控指令")
            return
        }
        guard connectionState == .ready, peripheral?.state == .connected else { return }

        guard let writes = planCoolingWrites(
            powerOn: powerOn,
            gear: gear,
            diablo: diablo,
            firmwareAI: firmwareAI,
            force: force
        ) else {
            return
        }

        prunePendingOperations(tag: .coolingControl)
        bridgeState.clearOutputLoadCache()
        for item in writes {
            enqueueWrite(
                uuid: item.uuid,
                data: item.data,
                tag: .coolingControl,
                postDelayMs: item.postDelayMs,
                note: item.note
            )
        }
    }

    /// Immediately prioritizes `0x1011 = 0x03` OFF at the front of the GATT queue (for sleep, quit, or emergency stops).
    public func emergencyTurnOff(immediateHardwareWrite: Bool = false) {
        abortGear0ProbeIfNeeded(reason: "触发紧急关闭制冷")
        expectingHardwareStopUntil = Date().addingTimeInterval(5.0)
        lastCommandedPowerOn = false
        lastCommandedGear = nil
        lastCommandedDiablo = false
        lastCommandedFirmwareAI = false
        bridgeState.clearOutputLoadCache()

        // Drop all non-essential queued operations so OFF fires without delay
        opQueue.removeAll { $0.tag != .emergencyOff }

        guard let p = peripheral, p.state == .connected,
              let powerChar = characteristicsByUUID[RedMagic8ProUUID.powerSwitch]
        else {
            return
        }

        let payload = RedMagic8ProProtocol.encodePower(.off)
        if immediateHardwareWrite {
            // For sleep/termination where the OS may suspend BLE within tens of milliseconds,
            // bypass waiting on any slow read in flight and issue writeWithResponse immediately.
            opTimeoutWorkItem?.cancel()
            nextOpDelayWorkItem?.cancel()
            bridgeState.setInFlightReadUUID(nil)
            inFlightOp = GATTOperation(
                tag: .emergencyOff,
                kind: .write(powerChar, payload, postDelayMs: 0),
                onComplete: nil
            )
            appendLog(
                .tx,
                characteristic: shortUUIDString(RedMagic8ProUUID.powerSwitch),
                rawPayload: payload,
                message: "紧急立即写入关闭制冷 (0x1011=03)"
            )
            p.writeValue(payload, for: powerChar, type: .withResponse)
            return
        }

        let op = GATTOperation(
            tag: .emergencyOff,
            kind: .write(powerChar, payload, postDelayMs: Self.modeSwitchSpacingMs),
            onComplete: nil
        )
        opQueue.insert(op, at: 0)
        appendLog(
            .warn,
            characteristic: shortUUIDString(RedMagic8ProUUID.powerSwitch),
            rawPayload: payload,
            message: "优先插队发送紧急关闭制冷 (0x1011=03)"
        )
        pumpQueueIfIdle()
    }

    /// Sets `0x1013` RGB lighting mode (`06 00 00 00` = OFF).
    public func setRGB(_ mode: CoolerRGBMode) {
        guard connectionState == .ready, peripheral?.state == .connected else { return }
        let payload = RedMagic8ProProtocol.encodeRGB(mode)
        prunePendingOperations(tag: .rgb)
        bridgeState.clearRGBCache()
        enqueueWrite(
            uuid: RedMagic8ProUUID.rgbLighting,
            data: payload,
            tag: .rgb,
            postDelayMs: Self.defaultInterOpDelayMs,
            note: "设置 RGB 灯效 (\(RedMagic8ProProtocol.hexString(payload)))"
        )
        updatePendingTelemetry { $0.currentRGB = mode }
    }

    /// Writes a `0x101F` protection config payload (defaults to `07 00 FF FF` unless explicitly changed).
    public func setProtectionConfig(_ config: ProtectionConfig) {
        guard connectionState == .ready, peripheral?.state == .connected else { return }
        let payload = config.encodedData
        enqueueWrite(
            uuid: RedMagic8ProUUID.tempProtection,
            data: payload,
            tag: .protection,
            postDelayMs: Self.defaultInterOpDelayMs,
            note: "写入 0x101F 保护配置 (\(RedMagic8ProProtocol.hexString(payload)))"
        )
        updatePendingTelemetry { $0.protectionConfig = config }
    }

    /// Sends a `0x101F` alert ACK preserving existing protection bits (`flags & 0x07 | 0x08`) and echoing `eventId`.
    public func acknowledgeProtectionAlert(eventId: UInt8) {
        guard connectionState == .ready, peripheral?.state == .connected else { return }
        let existingFlags = pendingTelemetry.protectionConfig?.flagsByte ?? ProtectionConfig.defaultEnabled.flagsByte
        let payload = RedMagic8ProProtocol.encodeProtectionAlertAck(existingFlags: existingFlags, eventId: eventId)
        enqueueWrite(
            uuid: RedMagic8ProUUID.tempProtection,
            data: payload,
            tag: .protection,
            postDelayMs: Self.defaultInterOpDelayMs,
            note: "确认硬件温度保护告警 eventId=\(eventId) (0x101F=\(RedMagic8ProProtocol.hexString(payload)))"
        )
        updatePendingTelemetry {
            if $0.activeAlert?.eventId == eventId {
                $0.activeAlert = nil
            }
        }
    }

    /// Refreshes all known GATT read characteristics (`0x1011`, `0x101C`, `0x101D`, `0x101F`, `0x1017`, `0x1018`, `0x1012`, `0x1013`, `0x2A28`, `0x2A26`, `0x1014`).
    public func refreshAllCharacteristics() {
        guard peripheral?.state == .connected else { return }
        appendLog(.info, message: "刷新全部 GATT 特征值读数")
        for uuid in RedMagic8ProUUID.initialReadCharacteristics {
            enqueueRead(uuid: uuid, tag: .diagnosticRead)
        }
    }

    /// Runs a guarded 5-second hardware bench test of Gear 0 (`0x1012 = 0x28`), watching live wattage
    /// and **immediately aborting back to safe Gear 1 (`0x2E`)** if power exceeds 15 W.
    public func runGuardedGear0Probe(onResult: @escaping @MainActor (Gear0ProbeResult) -> Void) {
        guard connectionState == .ready, peripheral?.state == .connected else {
            let result = Gear0ProbeResult(
                firmwareVersion: telemetry.firmwareVersion,
                peakWatts: 0,
                peakRPM: 0,
                triggeredOverdriveProtection: false,
                revertedToSafeGear1: false,
                summary: "未连接到散热器，无法执行 Gear 0 (0x28) 试探。"
            )
            lastGear0ProbeResult = result
            onResult(result)
            return
        }
        guard !isRunningGear0Probe else { return }

        isRunningGear0Probe = true
        gear0ProbePeakWatts = 0
        gear0ProbePeakRPM = 0
        gear0ProbeCompletion = onResult

        appendLog(.warn, message: "开始 5 秒 Gear 0 (0x1012=0x28) 安全试探（若功率 > 15W 将立即回退 0x2E）")
        prunePendingOperations(tag: .coolingControl)

        // Safe prerequisite sequence: AI OFF -> Diablo OFF -> Power ON -> unsafe probe byte 0x28
        enqueueWrite(
            uuid: RedMagic8ProUUID.aiAutoTemp,
            data: RedMagic8ProProtocol.encodeAIAutoTemp(enabled: false),
            tag: .benchProbe,
            postDelayMs: Self.modeSwitchSpacingMs,
            note: "[试探] 0x1018=00"
        )
        enqueueWrite(
            uuid: RedMagic8ProUUID.diabloMode,
            data: RedMagic8ProProtocol.encodeDiablo(enabled: false),
            tag: .benchProbe,
            postDelayMs: Self.modeSwitchSpacingMs,
            note: "[试探] 0x1017=00"
        )
        enqueueWrite(
            uuid: RedMagic8ProUUID.powerSwitch,
            data: RedMagic8ProProtocol.encodePower(.on),
            tag: .benchProbe,
            postDelayMs: Self.modeSwitchSpacingMs,
            note: "[试探] 0x1011=02"
        )
        enqueueWrite(
            uuid: RedMagic8ProUUID.coolingGear,
            data: Data([RedMagic8ProProtocol.unsafeBenchProbeGear0Byte]),
            tag: .benchProbe,
            postDelayMs: Self.defaultInterOpDelayMs,
            note: "[试探] 写入受监控测试字节 0x1012=28"
        ) { [weak self] _ in
            guard let self, self.isRunningGear0Probe else { return }
            self.startGear0ProbeMonitorWindow()
        }
    }

    /// Enables or disables live throttled `@Published eventLog` snapshots for the Diagnostics tab.
    /// When disabled (default), incoming BLE notifications stay in the internal non-`@Published` ring buffer with lazy hex formatting.
    public func setDiagnosticsCaptureEnabled(_ enabled: Bool) {
        isDiagnosticsCaptureEnabled = enabled
        bridgeState.setDiagnosticsCaptureEnabled(enabled)
        if enabled {
            syncEventLogSnapshot()
        } else {
            eventLogFlushWorkItem?.cancel()
            eventLogFlushWorkItem = nil
        }
    }

    /// Copies the current internal event log ring buffer into `@Published eventLog`, lazily formatting any unformatted hex payloads.
    public func syncEventLogSnapshot() {
        eventLogFlushWorkItem?.cancel()
        eventLogFlushWorkItem = nil
        let snapshot = materializeBufferedEventLog()
        eventLogDirty = false
        if eventLog != snapshot {
            eventLog = snapshot
        }
    }

    /// Clears the diagnostics hex event log (both internal ring buffer and published snapshot).
    public func clearEventLog() {
        eventLogFlushWorkItem?.cancel()
        eventLogFlushWorkItem = nil
        bufferedEventLog.removeAll()
        eventLogDirty = false
        if !eventLog.isEmpty {
            eventLog.removeAll()
        }
    }

    /// Formats a Markdown diagnostics snapshot of connection state, raw GATT readbacks, and recent hex log.
    public func formattedDiagnosticsSnapshot() -> String {
        let snapshotTelemetry = pendingTelemetry
        let recentEntries = materializeBufferedEventLog().suffix(40)

        var lines: [String] = []
        lines.append("## Macool BLE Diagnostics (8 Pro)")
        lines.append("- State: \(connectionState.displayTitle) (\(discoveredName ?? "N/A"))")
        lines.append("- FW / HW: \(snapshotTelemetry.firmwareVersion ?? "—") / \(snapshotTelemetry.hardwareVersion ?? "—")")
        lines.append("- Telemetry: Plate=\(snapshotTelemetry.coldPlateC.map { "\($0)°C" } ?? "—"), Power=\(snapshotTelemetry.watts.map { "\($0)W" } ?? "—"), RPM=\(snapshotTelemetry.fanRPM.map(String.init) ?? "—"), fanLimit=\(snapshotTelemetry.fanLimit), stopped=\(snapshotTelemetry.isHardwareStopped), firmwareAI=\(snapshotTelemetry.isFirmwareAIActive)")
        if let prot = snapshotTelemetry.protectionConfig {
            lines.append("- 0x101F Protection: `\(RedMagic8ProProtocol.hexString(prot.encodedData))` (master=\(prot.masterSwitch), hi=\(prot.highTempWarningEnable), lo=\(prot.lowTempWarningEnable), ack=\(prot.ackFlag))")
        }
        lines.append("")
        lines.append("### Raw GATT Readbacks")
        for key in snapshotTelemetry.lastRawReadbacks.keys.sorted() {
            if let data = snapshotTelemetry.lastRawReadbacks[key] {
                lines.append("- `0x\(key)`: `\(RedMagic8ProProtocol.hexString(data))`")
            }
        }
        if let probe = lastGear0ProbeResult {
            lines.append("")
            lines.append("### Gear 0 (`0x28`) Probe")
            lines.append("- \(probe.summary)")
        }
        lines.append("")
        lines.append("### Recent BLE Events (last \(recentEntries.count))")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withTime, .withFractionalSeconds]
        for entry in recentEntries {
            let ts = formatter.string(from: entry.timestamp)
            let chr = entry.characteristic.map { " [\($0)]" } ?? ""
            let hex = entry.hexPayload.map { " `\($0)`" } ?? ""
            lines.append("- `\(ts)` [\(entry.direction.rawValue)]\(chr)\(hex) \(entry.message)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Internal Test Hooks (Unit-Test Support Without Live Hardware)

    internal static func scanBackoffDelay(forAttempt attempt: Int) -> TimeInterval {
        guard !scanBackoffSchedule.isEmpty else { return 60.0 }
        let clamped = min(max(attempt, 0), scanBackoffSchedule.count - 1)
        return scanBackoffSchedule[clamped]
    }

    internal var _testScanBackoffIndex: Int {
        scanBackoffIndex
    }

    internal func _testAdvanceScanBackoffForTesting() -> TimeInterval {
        let delay = Self.scanBackoffDelay(forAttempt: scanBackoffIndex)
        scanBackoffIndex += 1
        return delay
    }

    internal var _testBufferedEventLogCount: Int {
        bufferedEventLog.count
    }

    internal func _testSetCommandedState(
        powerOn: Bool?,
        gear: CoolerGear? = nil,
        diablo: Bool? = nil,
        firmwareAI: Bool? = nil
    ) {
        lastCommandedPowerOn = powerOn
        lastCommandedGear = gear
        lastCommandedDiablo = diablo
        lastCommandedFirmwareAI = firmwareAI
        expectingHardwareStopUntil = nil
    }

    internal func _testIngestCharacteristicValue(uuid: CBUUID, data: Data, now: Date = Date()) {
        handleIncomingCharacteristicData(
            uuid: uuid,
            data: data,
            isNotify: uuid == RedMagic8ProUUID.statusNotify || uuid == RedMagic8ProUUID.fanRPMNotify || uuid == RedMagic8ProUUID.wattsNotify,
            now: now
        )
    }

    internal func _testFlushPendingTelemetry(now: Date = Date()) {
        guard pendingTelemetry.diff(from: telemetry) != .none else { return }
        publishPendingTelemetryNow(now: now, countsAsNumericThrottle: true)
    }

    // MARK: Private Scanning & Reconnect Logic

    private func beginScanning() {
        guard let central = centralManager, central.state == .poweredOn, !isYieldedToPhone, !isSystemSleeping else {
            return
        }
        directConnectTimeoutWorkItem?.cancel()
        directConnectTimeoutWorkItem = nil
        scanWindowWorkItem?.cancel()
        scanWindowWorkItem = nil
        scanUnfilteredStopWorkItem?.cancel()
        scanUnfilteredStopWorkItem = nil

        connectionState = .scanning
        let attemptIndex = scanBackoffIndex
        let allowUnfilteredFallback = (attemptIndex == 0)

        appendLog(.info, message: "开始 BLE 窗口扫描（服务 UUID 0x4A41，窗口 \(Int(Self.scanWindowDurationSeconds))s，第 \(attemptIndex + 1) 轮）")
        central.scanForPeripherals(
            withServices: [RedMagic8ProUUID.advertisingService],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        let windowItem = DispatchWorkItem { [weak self] in
            guard let self, let central = self.centralManager else { return }
            guard self.connectionState == .scanning, !self.isYieldedToPhone, !self.isSystemSleeping else {
                return
            }

            if allowUnfilteredFallback {
                self.appendLog(.info, message: "7 秒未见 0x4A41 广播，首轮短暂补充 3 秒全量过滤扫描 (0x08CA 05 08)")
                if !self.isBrowseDiscoveryMode {
                    central.stopScan()
                }
                central.scanForPeripherals(
                    withServices: nil,
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
                )

                let stopItem = DispatchWorkItem { [weak self] in
                    self?.finishScanWindowAndScheduleBackoff()
                }
                self.scanUnfilteredStopWorkItem = stopItem
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.firstAttemptUnfilteredFallbackSeconds, execute: stopItem)
            } else {
                self.finishScanWindowAndScheduleBackoff()
            }
        }
        scanWindowWorkItem = windowItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.scanWindowDurationSeconds, execute: windowItem)
    }

    private func finishScanWindowAndScheduleBackoff() {
        scanWindowWorkItem?.cancel()
        scanWindowWorkItem = nil
        scanUnfilteredStopWorkItem?.cancel()
        scanUnfilteredStopWorkItem = nil

        guard connectionState == .scanning, !isYieldedToPhone, !isSystemSleeping else { return }
        if !isBrowseDiscoveryMode {
            centralManager?.stopScan()
        }
        connectionState = .disconnected

        let delay = Self.scanBackoffDelay(forAttempt: scanBackoffIndex)
        scanBackoffIndex += 1
        appendLog(.info, message: "本轮 BLE 扫描结束，休眠 \(Int(delay)) 秒后再次尝试（退避第 \(scanBackoffIndex) 级）")

        reconnectWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.startScanOrReconnect()
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scheduleDiscoveryAutoStopTimer() {
        discoveryAutoStopWorkItem?.cancel()
        let autoStop = DispatchWorkItem { [weak self] in
            guard let self, self.isBrowseDiscoveryMode else { return }
            self.appendLog(.info, message: "添加散热器发现扫描已达 30 秒上限，自动停止扫描以节省电量")
            self.stopDiscoveryScan()
        }
        discoveryAutoStopWorkItem = autoStop
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.discoveryAutoStopSeconds, execute: autoStop)
    }

    private func beginDiscoveryScanOnPoweredCentral(_ central: CBCentralManager) {
        discoveryFallbackWorkItem?.cancel()
        appendLog(.info, message: "开始添加散热器 BLE 雷达扫描（优先服务 UUID 0x4A41，30s 自动停止）")
        central.scanForPeripherals(
            withServices: [RedMagic8ProUUID.advertisingService],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )

        // Fallback after 4s to unfiltered scan (strictly filtered off-main in didDiscover by CoolerModelDescriptor.match)
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, let central = self.centralManager, self.isBrowseDiscoveryMode, !self.isSystemSleeping else {
                return
            }
            self.appendLog(.info, message: "扩大添加散热器雷达扫描范围（按名称 / 厂商码 0x08CA 过滤）")
            central.stopScan()
            central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
            )
        }
        discoveryFallbackWorkItem = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: fallback)
    }

    private func upsertDiscoveredCooler(
        peripheral: CBPeripheral,
        bleName: String,
        rssi: Int,
        model: CoolerModelDescriptor,
        passiveSnapshot: PassiveAdvTelemetry?
    ) {
        discoveredPeripheralsByID[peripheral.identifier] = peripheral
        let item = DiscoveredCooler(
            id: peripheral.identifier,
            bleName: bleName,
            rssi: rssi,
            model: model,
            passiveSnapshot: passiveSnapshot,
            lastSeen: Date()
        )
        if let idx = discoveredCoolers.firstIndex(where: { $0.id == peripheral.identifier }) {
            discoveredCoolers[idx] = item
        } else {
            discoveredCoolers.append(item)
        }
        discoveredCoolers.sort { lhs, rhs in
            if lhs.model.isSupported != rhs.model.isSupported {
                return lhs.model.isSupported && !rhs.model.isSupported
            }
            if lhs.rssi != rhs.rssi {
                return lhs.rssi > rhs.rssi
            }
            return lhs.bleName.localizedCaseInsensitiveCompare(rhs.bleName) == .orderedAscending
        }
    }

    private func connectToPeripheral(_ target: CBPeripheral, nameHint: String?) {
        guard let central = centralManager else { return }
        directConnectTimeoutWorkItem?.cancel()
        directConnectTimeoutWorkItem = nil
        scanWindowWorkItem?.cancel()
        scanWindowWorkItem = nil
        scanUnfilteredStopWorkItem?.cancel()
        scanUnfilteredStopWorkItem = nil
        ignoredDisconnectPeripheralIDs.remove(target.identifier)
        if !isBrowseDiscoveryMode {
            central.stopScan()
        }
        peripheral = target
        activePeripheralID = target.identifier
        target.delegate = self
        if let nameHint, !nameHint.isEmpty {
            discoveredName = nameHint
        }
        connectionState = .connecting
        appendLog(.info, message: "正在连接 \(discoveredName ?? target.identifier.uuidString)…")
        central.connect(target, options: nil)
    }

    private func scheduleReconnectWithBackoff() {
        guard !isYieldedToPhone, !isSystemSleeping else { return }
        guard centralManager?.state == .poweredOn else { return }

        reconnectWorkItem?.cancel()
        let idx = min(reconnectAttempt, Self.reconnectBackoffSchedule.count - 1)
        let delay = Self.reconnectBackoffSchedule[idx]
        reconnectAttempt += 1

        appendLog(.info, message: "将在 \(Int(delay)) 秒后尝试自动重连（第 \(reconnectAttempt) 次）")
        let item = DispatchWorkItem { [weak self] in
            self?.startScanOrReconnect()
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scheduleWakeReconnectAfterDelay() {
        wakeReconnectWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isSystemSleeping, !self.isYieldedToPhone else { return }
            self.startScanOrReconnect()
        }
        wakeReconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    private func cancelReconnectTimers() {
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        directConnectTimeoutWorkItem?.cancel()
        directConnectTimeoutWorkItem = nil
        scanWindowWorkItem?.cancel()
        scanWindowWorkItem = nil
        scanUnfilteredStopWorkItem?.cancel()
        scanUnfilteredStopWorkItem = nil
        wakeReconnectWorkItem?.cancel()
        wakeReconnectWorkItem = nil
    }

    private func resetPeripheralSessionState() {
        opTimeoutWorkItem?.cancel()
        opTimeoutWorkItem = nil
        nextOpDelayWorkItem?.cancel()
        nextOpDelayWorkItem = nil
        telemetryFlushWorkItem?.cancel()
        telemetryFlushWorkItem = nil
        pendingTelemetry = telemetry
        opQueue.removeAll()
        inFlightOp = nil
        bridgeState.resetSession()
        characteristicsByUUID.removeAll()
        discoveredControlService = false
        discoveredDeviceInfoService = false
        hasQueuedInitSequence = false
        lastCommandedPowerOn = nil
        lastCommandedGear = nil
        lastCommandedDiablo = nil
        lastCommandedFirmwareAI = nil
        hasDisabledAIAutoTempThisSession = false
        expectingHardwareStopUntil = nil
        lastHandledAlertEventId = nil
        peripheral = nil
        activePeripheralID = nil
    }

    private func updateStateForBluetoothStatus(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            if isBrowseDiscoveryMode, let central = centralManager, !isSystemSleeping {
                beginDiscoveryScanOnPoweredCentral(central)
            }
            if pendingWakeReconnect && !isSystemSleeping && !isYieldedToPhone {
                pendingWakeReconnect = false
                scheduleWakeReconnectAfterDelay()
            } else if !isBrowseDiscoveryMode && !suppressAutoReconnectOnDisconnect && !isYieldedToPhone && !isSystemSleeping && peripheral == nil {
                startScanOrReconnect()
            }
        case .poweredOff:
            cancelReconnectTimers()
            connectionState = .bluetoothUnavailable(reason: "蓝牙已关闭")
        case .unauthorized:
            cancelReconnectTimers()
            connectionState = .bluetoothUnavailable(reason: "缺少蓝牙权限")
        case .unsupported:
            cancelReconnectTimers()
            connectionState = .bluetoothUnavailable(reason: "设备不支持低功耗蓝牙")
        case .resetting:
            cancelReconnectTimers()
            connectionState = .bluetoothUnavailable(reason: "蓝牙正在重置")
        case .unknown:
            connectionState = .disconnected
        @unknown default:
            cancelReconnectTimers()
            connectionState = .bluetoothUnavailable(reason: "蓝牙状态未知")
        }
    }

    // MARK: Private Initialization Sequence

    private func runPostDiscoveryInitSequenceIfReady() {
        guard !hasQueuedInitSequence, discoveredControlService else { return }
        hasQueuedInitSequence = true

        appendLog(.info, message: "开始 8 Pro 建链初始化：订阅 0x1015 / 0x1019 / 0x101A 并轮询特征值")

        // 1. Subscribe CCCD on 0x1015, 0x1019, 0x101A
        for uuid in RedMagic8ProUUID.notifyCharacteristics {
            enqueueSetNotify(uuid: uuid, enabled: true, tag: .initSequence)
        }

        // 2. Initial readback sequence across control & device information characteristics
        let availableReads = RedMagic8ProUUID.initialReadCharacteristics.filter { characteristicsByUUID[$0] != nil }
        if availableReads.isEmpty {
            markConnectionReady()
            return
        }

        for (index, uuid) in availableReads.enumerated() {
            let isLast = (index == availableReads.count - 1)
            enqueueRead(uuid: uuid, tag: .initSequence) { [weak self] _ in
                if isLast {
                    self?.markConnectionReady()
                }
            }
        }
    }

    private func markConnectionReady() {
        guard peripheral?.state == .connected, !isYieldedToPhone, !isSystemSleeping else { return }
        if connectionState != .ready {
            connectionState = .ready
            appendLog(.info, message: "散热器 8 Pro 初始化完成，已就绪（readBackReflectsState=false）")
            onReady?()
        }
    }

    // MARK: Private Guarded Gear 0 Probe

    private func startGear0ProbeMonitorWindow() {
        gear0ProbePollTimer?.invalidate()
        gear0ProbePollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunningGear0Probe else { return }
                self.enqueueRead(uuid: RedMagic8ProUUID.wattsRead, tag: .benchProbe)
                self.enqueueRead(uuid: RedMagic8ProUUID.fanRPMRead, tag: .benchProbe)
            }
        }

        gear0ProbeFinishWorkItem?.cancel()
        let finishItem = DispatchWorkItem { [weak self] in
            self?.finishGear0Probe(triggeredOverdrive: false)
        }
        gear0ProbeFinishWorkItem = finishItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: finishItem)
    }

    private func checkGear0ProbeTelemetry(watts: Int?, rpm: Int?) {
        guard isRunningGear0Probe else { return }
        if let rpm {
            gear0ProbePeakRPM = max(gear0ProbePeakRPM, rpm)
        }
        if let watts {
            gear0ProbePeakWatts = max(gear0ProbePeakWatts, watts)
            if watts > 15 {
                appendLog(.warn, message: "[试探中止] Gear 0 (0x28) 检测到功率 \(watts)W > 15W，立即回退安全 1档 (0x2E)！")
                finishGear0Probe(triggeredOverdrive: true)
            }
        }
    }

    private func finishGear0Probe(triggeredOverdrive: Bool) {
        guard isRunningGear0Probe else { return }
        isRunningGear0Probe = false
        gear0ProbePollTimer?.invalidate()
        gear0ProbePollTimer = nil
        gear0ProbeFinishWorkItem?.cancel()
        gear0ProbeFinishWorkItem = nil

        prunePendingOperations(tag: .benchProbe)

        let reverted: Bool
        if peripheral?.state == .connected {
            enqueueWrite(
                uuid: RedMagic8ProUUID.coolingGear,
                data: RedMagic8ProProtocol.encodeGear(.gear1),
                tag: .coolingControl,
                postDelayMs: Self.defaultInterOpDelayMs,
                note: "[试探结束] 回退安全 1档 (0x1012=2E)"
            )
            lastCommandedPowerOn = true
            lastCommandedGear = .gear1
            lastCommandedDiablo = false
            lastCommandedFirmwareAI = false
            reverted = true
        } else {
            reverted = false
        }

        let fw = telemetry.firmwareVersion ?? "未知固件"
        let summary: String
        if triggeredOverdrive {
            summary = "固件 \(fw) 存在 <0x2E 满载异动：写入 0x28 峰值达 \(gear0ProbePeakWatts)W / \(gear0ProbePeakRPM) RPM（>15W），已自动回退 0x2E。请继续禁用 0x28。"
        } else {
            summary = "固件 \(fw) 的 Gear 0 (0x28) 5秒试探安全：峰值 \(gear0ProbePeakWatts)W / \(gear0ProbePeakRPM) RPM（≤15W），已自动恢复至安全 1档 (0x2E)。"
        }

        let result = Gear0ProbeResult(
            firmwareVersion: telemetry.firmwareVersion,
            peakWatts: gear0ProbePeakWatts,
            peakRPM: gear0ProbePeakRPM,
            triggeredOverdriveProtection: triggeredOverdrive,
            revertedToSafeGear1: reverted,
            summary: summary
        )
        lastGear0ProbeResult = result
        appendLog(triggeredOverdrive ? .warn : .info, message: summary)
        let cb = gear0ProbeCompletion
        gear0ProbeCompletion = nil
        cb?(result)
    }

    private func abortGear0ProbeIfNeeded(reason: String) {
        guard isRunningGear0Probe else { return }
        isRunningGear0Probe = false
        gear0ProbePollTimer?.invalidate()
        gear0ProbePollTimer = nil
        gear0ProbeFinishWorkItem?.cancel()
        gear0ProbeFinishWorkItem = nil
        prunePendingOperations(tag: .benchProbe)

        let result = Gear0ProbeResult(
            firmwareVersion: telemetry.firmwareVersion,
            peakWatts: gear0ProbePeakWatts,
            peakRPM: gear0ProbePeakRPM,
            triggeredOverdriveProtection: false,
            revertedToSafeGear1: false,
            summary: "Gear 0 (0x28) 试探已中断：\(reason)。"
        )
        lastGear0ProbeResult = result
        let cb = gear0ProbeCompletion
        gear0ProbeCompletion = nil
        cb?(result)
    }

    // MARK: Private FIFO GATT Queue Engine

    private func enqueueRead(
        uuid: CBUUID,
        tag: GATTOpTag,
        onComplete: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard let char = characteristicsByUUID[uuid] else {
            onComplete?(false)
            return
        }
        opQueue.append(GATTOperation(tag: tag, kind: .read(char), onComplete: onComplete))
        pumpQueueIfIdle()
    }

    private func enqueueSetNotify(
        uuid: CBUUID,
        enabled: Bool,
        tag: GATTOpTag,
        onComplete: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard let char = characteristicsByUUID[uuid] else {
            onComplete?(false)
            return
        }
        opQueue.append(GATTOperation(tag: tag, kind: .setNotify(char, enabled), onComplete: onComplete))
        pumpQueueIfIdle()
    }

    private func enqueueWrite(
        uuid: CBUUID,
        data: Data,
        tag: GATTOpTag,
        postDelayMs: Int,
        note: String,
        onComplete: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard let char = characteristicsByUUID[uuid] else {
            appendLog(.warn, characteristic: shortUUIDString(uuid), message: "特征值未发现，跳过写入：\(note)")
            onComplete?(false)
            return
        }
        // Extra defense-in-depth: never allow non-probe manual writes to send < 0x28 to 0x1012
        var safeData = data
        if uuid == RedMagic8ProUUID.coolingGear && tag != .benchProbe, let first = data.first {
            let clamped = RedMagic8ProProtocol.clampSafeGearByte(first)
            if clamped != first {
                safeData = Data([clamped])
                appendLog(.warn, characteristic: "1012", message: "底层防呆拦截非法档位字节 0x\(String(format: "%02X", first)) -> 已钳位至 0x\(String(format: "%02X", clamped))")
            }
        }
        opQueue.append(GATTOperation(tag: tag, kind: .write(char, safeData, postDelayMs: postDelayMs), onComplete: onComplete))
        pumpQueueIfIdle()
    }

    private func prunePendingOperations(tag: GATTOpTag) {
        opQueue.removeAll { $0.tag == tag }
    }

    private func pumpQueueIfIdle() {
        guard inFlightOp == nil, !opQueue.isEmpty else { return }
        guard let p = peripheral, p.state == .connected else {
            opQueue.removeAll()
            return
        }

        let op = opQueue.removeFirst()
        inFlightOp = op

        // Watchdog timeout so a lost callback never stalls the queue
        opTimeoutWorkItem?.cancel()
        let opID = op.id
        let timeoutItem = DispatchWorkItem { [weak self] in
            guard let self, self.inFlightOp?.id == opID else { return }
            self.appendLog(
                .warn,
                characteristic: self.shortUUIDString(op.kind.characteristic.uuid),
                message: "GATT 操作超时 (\(Self.gattOpTimeoutSeconds)s)，继续队列下一项"
            )
            self.completeInFlightOperation(success: false, postDelayMs: Self.defaultInterOpDelayMs)
        }
        opTimeoutWorkItem = timeoutItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.gattOpTimeoutSeconds, execute: timeoutItem)

        switch op.kind {
        case let .read(char):
            bridgeState.setInFlightReadUUID(char.uuid)
            p.readValue(for: char)

        case let .write(char, data, _):
            bridgeState.setInFlightReadUUID(nil)
            appendLog(
                .tx,
                characteristic: shortUUIDString(char.uuid),
                rawPayload: data,
                message: "WriteWithResponse"
            )
            p.writeValue(data, for: char, type: .withResponse)

        case let .setNotify(char, enabled):
            bridgeState.setInFlightReadUUID(nil)
            appendLog(
                .info,
                characteristic: shortUUIDString(char.uuid),
                message: enabled ? "订阅 Notify (CCCD 0x2902)" : "取消订阅 Notify"
            )
            p.setNotifyValue(enabled, for: char)
        }
    }

    private func completeInFlightOperation(success: Bool, postDelayMs: Int) {
        opTimeoutWorkItem?.cancel()
        opTimeoutWorkItem = nil
        bridgeState.setInFlightReadUUID(nil)

        let finished = inFlightOp
        inFlightOp = nil
        finished?.onComplete?(success)

        nextOpDelayWorkItem?.cancel()
        let delaySec = Double(max(0, postDelayMs)) / 1000.0
        if delaySec == 0 {
            pumpQueueIfIdle()
        } else {
            let nextItem = DispatchWorkItem { [weak self] in
                self?.pumpQueueIfIdle()
            }
            nextOpDelayWorkItem = nextItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delaySec, execute: nextItem)
        }
    }

    // MARK: Telemetry Coalescing & Diffing

    private func updatePendingTelemetry(now: Date = Date(), _ mutate: (inout CoolerTelemetry) -> Void) {
        mutate(&pendingTelemetry)
        commitPendingTelemetry(now: now)
    }

    private func commitPendingTelemetry(now: Date = Date()) {
        let diff = pendingTelemetry.diff(from: telemetry)
        switch diff {
        case .none:
            return
        case .discrete:
            publishPendingTelemetryNow(now: now, countsAsNumericThrottle: false)
        case .numericOnly:
            if let lastPublish = lastNumericTelemetryPublishAt {
                let elapsed = now.timeIntervalSince(lastPublish)
                if elapsed >= Self.numericTelemetryCoalesceInterval {
                    publishPendingTelemetryNow(now: now, countsAsNumericThrottle: true)
                } else {
                    schedulePendingTelemetryFlush(after: Self.numericTelemetryCoalesceInterval - elapsed)
                }
            } else {
                publishPendingTelemetryNow(now: now, countsAsNumericThrottle: true)
            }
        }
    }

    private func schedulePendingTelemetryFlush(after delay: TimeInterval) {
        guard telemetryFlushWorkItem == nil else { return }
        let clampedDelay = max(0.05, delay)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.telemetryFlushWorkItem = nil
            guard self.pendingTelemetry.diff(from: self.telemetry) != .none else { return }
            self.publishPendingTelemetryNow(now: Date(), countsAsNumericThrottle: true)
        }
        telemetryFlushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + clampedDelay, execute: item)
    }

    private func publishPendingTelemetryNow(now: Date, countsAsNumericThrottle: Bool) {
        telemetryFlushWorkItem?.cancel()
        telemetryFlushWorkItem = nil

        let previousColdPlateC = telemetry.coldPlateC
        pendingTelemetry.lastUpdated = now
        telemetry = pendingTelemetry
        if countsAsNumericThrottle {
            lastNumericTelemetryPublishAt = now
        }

        if let newColdPlateC = telemetry.coldPlateC, newColdPlateC != previousColdPlateC {
            onColdPlateTempChanged?(Double(newColdPlateC))
        }
    }

    // MARK: Incoming Telemetry & Readback Parsing

    private func handleIncomingCharacteristicData(uuid: CBUUID, data: Data, isNotify: Bool, now: Date = Date()) {
        let key = shortUUIDString(uuid)

        if !isNotify {
            pendingTelemetry.lastRawReadbacks[key] = data
        }

        switch uuid {
        case RedMagic8ProUUID.statusNotify:
            appendLog(.notify, characteristic: key, rawPayload: data, message: "Status mux frame", timestamp: now)
            if let frame = RedMagic8ProProtocol.decodeStatusFrame(data) {
                applyStatusFrame(frame, now: now)
            }

        case RedMagic8ProUUID.fanRPMNotify, RedMagic8ProUUID.fanRPMRead:
            if let rpm = RedMagic8ProProtocol.decodeFanRPM(data) {
                pendingTelemetry.fanRPM = rpm
                appendLog(isNotify ? .notify : .rx, characteristic: key, rawPayload: data, message: "Fan RPM = \(rpm)", timestamp: now)
                checkGear0ProbeTelemetry(watts: nil, rpm: rpm)
            }

        case RedMagic8ProUUID.wattsNotify, RedMagic8ProUUID.wattsRead:
            if let watts = RedMagic8ProProtocol.decodeWatts(data) {
                pendingTelemetry.watts = watts
                appendLog(isNotify ? .notify : .rx, characteristic: key, rawPayload: data, message: "Power = \(watts)W", timestamp: now)
                checkGear0ProbeTelemetry(watts: watts, rpm: nil)
            }

        case RedMagic8ProUUID.coldPlateTemp:
            if let tempC = RedMagic8ProProtocol.decodeColdPlateTemp(data) {
                pendingTelemetry.coldPlateC = tempC
                appendLog(.rx, characteristic: key, rawPayload: data, message: "Cold Plate = \(tempC)°C (Int8 - 6)", timestamp: now)
            }

        case RedMagic8ProUUID.tempProtection:
            if let config = RedMagic8ProProtocol.decodeProtectionConfig(data) {
                pendingTelemetry.protectionConfig = config
                appendLog(
                    .rx,
                    characteristic: key,
                    rawPayload: data,
                    message: "Protection master=\(config.masterSwitch) hi=\(config.highTempWarningEnable) lo=\(config.lowTempWarningEnable)",
                    timestamp: now
                )
            }

        case RedMagic8ProUUID.aiAutoTemp:
            if let byte = data.first {
                let enabled = (byte != 0)
                pendingTelemetry.aiAutoTempEnabled = enabled
                pendingTelemetry.isFirmwareAIActive = enabled
                appendLog(.rx, characteristic: key, rawPayload: data, message: "AI Auto-Temp = \(enabled ? "ON" : "OFF")", timestamp: now)
            }

        case RedMagic8ProUUID.diabloMode:
            if let byte = data.first {
                pendingTelemetry.diabloModeEnabled = (byte != 0)
                appendLog(.rx, characteristic: key, rawPayload: data, message: "Diablo Mode = \(byte != 0 ? "ON" : "OFF")", timestamp: now)
            }

        case RedMagic8ProUUID.rgbLighting:
            if let rgb = CoolerRGBMode.decode(data) {
                pendingTelemetry.currentRGB = rgb
            }
            appendLog(.rx, characteristic: key, rawPayload: data, message: "RGB Readback", timestamp: now)

        case RedMagic8ProUUID.powerSwitch:
            // Readback trap immunity: never echo 0x1011=02 back as desired state
            appendLog(.rx, characteristic: key, rawPayload: data, message: "Power Readback (diagnostic only; readBackReflectsState=false)", timestamp: now)

        case RedMagic8ProUUID.coolingGear:
            // Readback trap immunity: never echo 0x1012=00 back to hardware!
            appendLog(.rx, characteristic: key, rawPayload: data, message: "Gear Readback (diagnostic only; readBackReflectsState=false)", timestamp: now)

        case RedMagic8ProUUID.softwareRevision:
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)), !str.isEmpty {
                pendingTelemetry.firmwareVersion = str
                appendLog(.rx, characteristic: key, rawPayload: data, message: "Firmware = \(str)", timestamp: now)
            }

        case RedMagic8ProUUID.hardwareRevision:
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)), !str.isEmpty {
                pendingTelemetry.hardwareVersion = str
                appendLog(.rx, characteristic: key, rawPayload: data, message: "Hardware = \(str)", timestamp: now)
            }

        default:
            appendLog(isNotify ? .notify : .rx, characteristic: key, rawPayload: data, message: "Characteristic update", timestamp: now)
        }

        commitPendingTelemetry(now: now)
    }

    private func applyStatusFrame(_ frame: StatusFrame, now: Date) {
        switch frame {
        case .powerState:
            break

        case .coolingGear:
            break

        case let .rgbLighting(_, mode):
            if let mode {
                pendingTelemetry.currentRGB = mode
            }

        case let .coldPlateTemp(celsius, _):
            pendingTelemetry.coldPlateC = celsius

        case let .outputLoad(state, _):
            pendingTelemetry.isFirmwareAIActive = state.isFirmwareAIActive
            if state.isStopped {
                let wasRunningUnderHostControl = (lastCommandedPowerOn == true)
                let hostExpectedStop = expectingHardwareStopUntil.map { now <= $0 } ?? false

                pendingTelemetry.isHardwareStopped = true
                pendingTelemetry.fanRPM = 0
                commitPendingTelemetry(now: now)

                if wasRunningUnderHostControl && !hostExpectedStop && !isRunningGear0Probe {
                    lastCommandedPowerOn = false
                    lastCommandedGear = nil
                    lastCommandedDiablo = false
                    lastCommandedFirmwareAI = false
                    appendLog(.warn, characteristic: "1015", message: "检测到散热器物理按键停止 (05 7F)，已暂停自动写入并通知控制器", timestamp: now)
                    onUnexpectedHardwareStop?()
                }
            } else {
                pendingTelemetry.isHardwareStopped = false
            }

        case let .fanLimit(maxGear):
            pendingTelemetry.fanLimit = max(0, min(maxGear, 8))

        case let .fanRPM(rpm):
            pendingTelemetry.fanRPM = rpm
            checkGear0ProbeTelemetry(watts: nil, rpm: rpm)

        case let .watts(watts):
            pendingTelemetry.watts = watts
            checkGear0ProbeTelemetry(watts: watts, rpm: nil)

        case let .temperatureWarning(type, eventId, rawTempByte):
            if lastHandledAlertEventId == eventId {
                return
            }
            lastHandledAlertEventId = eventId
            let alert = TemperatureWarningAlert(
                type: type,
                eventId: eventId,
                rawTemperatureByte: rawTempByte,
                receivedAt: now
            )
            pendingTelemetry.activeAlert = alert
            commitPendingTelemetry(now: now)
            appendLog(
                .warn,
                characteristic: "1015",
                message: "\(type.displayTitle) (eventId=\(eventId), rawTemp=\(alert.reportedTempSignedC))",
                timestamp: now
            )
            onProtectionAlert?(alert)

        case .unknown:
            break
        }
    }

    // MARK: Logging Helpers

    private func shortUUIDString(_ uuid: CBUUID) -> String {
        uuid.uuidString.uppercased()
    }

    private func appendLog(
        _ direction: BLELogDirection,
        characteristic: String? = nil,
        rawPayload: Data? = nil,
        hexPayload: String? = nil,
        message: String,
        timestamp: Date = Date()
    ) {
        let entry = BufferedLogEntry(
            timestamp: timestamp,
            direction: direction,
            characteristic: characteristic,
            rawPayload: rawPayload,
            preformattedHex: hexPayload,
            message: message
        )
        bufferedEventLog.append(entry)
        if bufferedEventLog.count > Self.maxEventLogEntries {
            bufferedEventLog.removeFirst(bufferedEventLog.count - Self.maxEventLogEntries)
        }
        eventLogDirty = true

        if isDiagnosticsCaptureEnabled {
            scheduleDiagnosticsEventLogFlush()
        }
    }

    private func scheduleDiagnosticsEventLogFlush() {
        guard isDiagnosticsCaptureEnabled, eventLogFlushWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.eventLogFlushWorkItem = nil
            guard self.isDiagnosticsCaptureEnabled, self.eventLogDirty else { return }
            self.syncEventLogSnapshot()
        }
        eventLogFlushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.diagnosticsLogCoalesceInterval, execute: item)
    }

    private func materializeBufferedEventLog() -> [BLELogEntry] {
        var result: [BLELogEntry] = []
        result.reserveCapacity(bufferedEventLog.count)
        for index in bufferedEventLog.indices {
            result.append(bufferedEventLog[index].materialize())
        }
        return result
    }

    private nonisolated func runOnMainActor(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(work)
            }
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension CoolerBLEManager: CBCentralManagerDelegate {
    public nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        runOnMainActor { [weak self] in
            guard let self else { return }
            self.appendLog(.info, message: "CoreBluetooth 状态变更: \(state.rawValue)")
            self.updateStateForBluetoothStatus(state)
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        // Perform name/manufacturer matching off-main on `bleQueue` so non-RedMagic devices cause zero MainActor wakeups.
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let mfrData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        guard let model = CoolerModelDescriptor.match(name: advName, manufacturerData: mfrData) else {
            return
        }

        let rssiValue = RSSI.intValue
        let trimmed = advName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (trimmed?.isEmpty == false) ? trimmed! : model.displayName
        let snapshot = mfrData.flatMap(RedMagic8ProDiscovery.decodeAdvertisingSnapshot(manufacturerData:))
        let peripheralBox = UncheckedSendableBox(value: peripheral)

        runOnMainActor { [weak self] in
            guard let self, !self.isSystemSleeping else { return }
            let peripheral = peripheralBox.value

            self.upsertDiscoveredCooler(
                peripheral: peripheral,
                bleName: resolvedName,
                rssi: rssiValue,
                model: model,
                passiveSnapshot: snapshot
            )

            // When user is interactively browsing in AddCoolerSheet, populate radar list without hijacking connection.
            if self.isBrowseDiscoveryMode {
                return
            }

            guard !self.isYieldedToPhone, !self.suppressAutoReconnectOnDisconnect else { return }
            guard model.isSupported else { return }
            if let targetID = self.targetAutoConnectPeripheralID, targetID != peripheral.identifier {
                return
            }
            guard self.peripheral == nil else { return }

            self.rssi = rssiValue
            if let mfrData, let snapshot {
                if let tempC = snapshot.coldPlateTempC {
                    self.updatePendingTelemetry { $0.coldPlateC = tempC }
                }
                self.appendLog(
                    .info,
                    rawPayload: mfrData,
                    message: "发现 \(model.displayName) (\(resolvedName), RSSI=\(rssiValue))"
                )
            } else {
                self.appendLog(.info, message: "发现 \(model.displayName) (\(resolvedName), RSSI=\(rssiValue))")
            }

            self.connectToPeripheral(peripheral, nameHint: resolvedName)
        }
    }

    public nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let peripheralBox = UncheckedSendableBox(value: peripheral)
        let peripheralID = peripheral.identifier
        let peripheralName = peripheral.name

        runOnMainActor { [weak self] in
            guard let self else { return }
            guard self.peripheral == nil || self.peripheral?.identifier == peripheralID else {
                return
            }
            let peripheral = peripheralBox.value
            self.ignoredDisconnectPeripheralIDs.remove(peripheralID)
            self.reconnectAttempt = 0
            self.scanBackoffIndex = 0
            self.suppressAutoReconnectOnDisconnect = false
            self.targetAutoConnectPeripheralID = nil
            self.cancelReconnectTimers()
            self.peripheral = peripheral
            self.activePeripheralID = peripheralID
            self.userDefaults.set(peripheralID.uuidString, forKey: Self.savedPeripheralUUIDKey)
            if let peripheralName, !peripheralName.isEmpty {
                self.discoveredName = peripheralName
            }
            self.connectionState = .discovering
            self.appendLog(.info, message: "已建立 BLE 链路，开始发现 GATT 服务 (d52082ad / 180A)")
            peripheral.discoverServices([
                RedMagic8ProUUID.controlService,
                RedMagic8ProUUID.deviceInfoService,
            ])
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let errorDesc = error?.localizedDescription

        runOnMainActor { [weak self] in
            guard let self else { return }
            if self.ignoredDisconnectPeripheralIDs.remove(peripheralID) != nil,
               self.peripheral?.identifier != peripheralID
            {
                return
            }
            guard self.peripheral?.identifier == peripheralID else {
                return
            }
            self.appendLog(.error, message: "连接失败：\(errorDesc ?? "未知错误")")
            self.resetPeripheralSessionState()
            if self.isYieldedToPhone {
                self.connectionState = .yieldedToPhone
            } else if self.isSystemSleeping {
                self.connectionState = .sleeping
            } else {
                self.connectionState = .disconnected
                if !self.suppressAutoReconnectOnDisconnect {
                    self.scheduleReconnectWithBackoff()
                }
            }
        }
    }

    public nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let errorDesc = error?.localizedDescription

        runOnMainActor { [weak self] in
            guard let self else { return }
            if self.ignoredDisconnectPeripheralIDs.remove(peripheralID) != nil,
               self.peripheral?.identifier != peripheralID
            {
                return
            }
            // Ignore delayed disconnect events from a previously replaced or already-cancelled peripheral
            if let active = self.peripheral, active.identifier != peripheralID {
                self.appendLog(.info, message: "已切换断开旧外设 (\(peripheralID.uuidString.prefix(8))…)")
                return
            }
            guard self.peripheral != nil else {
                return
            }
            self.abortGear0ProbeIfNeeded(reason: "BLE 连接已断开")
            if let errorDesc {
                self.appendLog(.warn, message: "蓝牙意外断开：\(errorDesc)")
            } else {
                self.appendLog(.info, message: "蓝牙连接已断开")
            }
            self.resetPeripheralSessionState()
            if self.isYieldedToPhone {
                self.connectionState = .yieldedToPhone
            } else if self.isSystemSleeping {
                self.connectionState = .sleeping
            } else {
                self.connectionState = .disconnected
                if !self.suppressAutoReconnectOnDisconnect {
                    self.scheduleReconnectWithBackoff()
                }
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension CoolerBLEManager: CBPeripheralDelegate {
    public nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let peripheralBox = UncheckedSendableBox(value: peripheral)
        let peripheralID = peripheral.identifier
        let errorDesc = error?.localizedDescription
        let serviceBoxes = (peripheral.services ?? []).map(UncheckedSendableBox.init(value:))

        runOnMainActor { [weak self] in
            guard let self, self.peripheral?.identifier == peripheralID else { return }
            if let errorDesc {
                self.appendLog(.error, message: "发现服务失败：\(errorDesc)")
                return
            }
            let peripheral = peripheralBox.value
            for serviceBox in serviceBoxes {
                let service = serviceBox.value
                if RedMagic8ProUUID.ignoredOTAServices.contains(service.uuid) {
                    self.appendLog(.info, message: "已忽略 Telink OTA 服务 \(service.uuid.uuidString)")
                    continue
                }
                if service.uuid == RedMagic8ProUUID.controlService || service.uuid == RedMagic8ProUUID.deviceInfoService {
                    peripheral.discoverCharacteristics(nil, for: service)
                }
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let serviceUUID = service.uuid
        let errorDesc = error?.localizedDescription
        let charBoxes = (service.characteristics ?? []).map(UncheckedSendableBox.init(value:))
        let hasDeviceInfoService = peripheral.services?.contains(where: { $0.uuid == RedMagic8ProUUID.deviceInfoService }) ?? false

        runOnMainActor { [weak self] in
            guard let self, self.peripheral?.identifier == peripheralID else { return }
            if let errorDesc {
                self.appendLog(.error, message: "发现特征值失败 (\(serviceUUID.uuidString))：\(errorDesc)")
                return
            }
            for charBox in charBoxes {
                let char = charBox.value
                self.characteristicsByUUID[char.uuid] = char
            }
            if serviceUUID == RedMagic8ProUUID.controlService {
                self.discoveredControlService = true
            } else if serviceUUID == RedMagic8ProUUID.deviceInfoService {
                self.discoveredDeviceInfoService = true
            }

            // Wait briefly if DeviceInfo service exists on peripheral and hasn't reported chars yet
            if self.discoveredControlService && (!hasDeviceInfoService || self.discoveredDeviceInfoService) {
                self.runPostDiscoveryInitSequenceIfReady()
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let uuid = characteristic.uuid
        let isNotifying = characteristic.isNotifying
        let errorDesc = error?.localizedDescription

        runOnMainActor { [weak self] in
            guard let self, self.peripheral?.identifier == peripheralID else { return }
            let key = self.shortUUIDString(uuid)
            if let errorDesc {
                self.appendLog(.error, characteristic: key, message: "订阅 Notify 失败：\(errorDesc)")
            } else {
                self.appendLog(.info, characteristic: key, message: "Notify 订阅状态 = \(isNotifying)")
            }

            if case let .setNotify(inFlightChar, _) = self.inFlightOp?.kind,
               inFlightChar.uuid == uuid
            {
                self.completeInFlightOperation(success: errorDesc == nil, postDelayMs: Self.defaultInterOpDelayMs)
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        // Copy characteristic value synchronously on `bleQueue` before CoreBluetooth can overwrite it.
        let peripheralID = peripheral.identifier
        let uuid = characteristic.uuid
        let value = characteristic.value
        let errorDesc = error?.localizedDescription

        guard bridgeState.shouldForwardValueUpdate(uuid: uuid, data: value, errorDesc: errorDesc) else {
            return
        }

        runOnMainActor { [weak self] in
            guard let self, self.peripheral?.identifier == peripheralID else { return }
            let key = self.shortUUIDString(uuid)
            let isMatchingReadOp: Bool
            if case let .read(inFlightChar) = self.inFlightOp?.kind, inFlightChar.uuid == uuid {
                isMatchingReadOp = true
            } else {
                isMatchingReadOp = false
            }

            if let errorDesc {
                self.appendLog(.error, characteristic: key, message: "读取/通知异常：\(errorDesc)")
            } else if let value, !value.isEmpty {
                self.handleIncomingCharacteristicData(
                    uuid: uuid,
                    data: value,
                    isNotify: !isMatchingReadOp
                )
            }

            if isMatchingReadOp {
                self.completeInFlightOperation(success: errorDesc == nil, postDelayMs: Self.defaultInterOpDelayMs)
            }
        }
    }

    public nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let peripheralID = peripheral.identifier
        let uuid = characteristic.uuid
        let errorDesc = error?.localizedDescription

        if uuid == RedMagic8ProUUID.powerSwitch {
            bridgeState.markPowerWriteAckedIfExpecting()
        }

        runOnMainActor { [weak self] in
            guard let self, self.peripheral?.identifier == peripheralID else { return }
            let key = self.shortUUIDString(uuid)
            if let errorDesc {
                self.appendLog(.error, characteristic: key, message: "写入失败：\(errorDesc)")
            }

            if case let .write(inFlightChar, _, postDelayMs) = self.inFlightOp?.kind,
               inFlightChar.uuid == uuid
            {
                self.completeInFlightOperation(success: errorDesc == nil, postDelayMs: postDelayMs)
            }
        }
    }
}
