import Foundation
import IOKit

/// Snapshot of temperature and power readings decoded from `AppleSMC` without root privileges.
public struct AppleSMCReadings: Sendable, Equatable {
    public let cpuPCoreTemps: [Double]
    public let cpuECoreTemps: [Double]
    public let gpuTemps: [Double]
    public let socPeakTemps: [Double]
    public let chassisTemps: [Double]
    public let batteryTemps: [Double]
    public let systemPowerW: Double?
    public let sensorCount: Int
    public let pollDurationMs: Double

    public init(
        cpuPCoreTemps: [Double],
        cpuECoreTemps: [Double],
        gpuTemps: [Double],
        socPeakTemps: [Double],
        chassisTemps: [Double],
        batteryTemps: [Double],
        systemPowerW: Double?,
        sensorCount: Int,
        pollDurationMs: Double
    ) {
        self.cpuPCoreTemps = cpuPCoreTemps
        self.cpuECoreTemps = cpuECoreTemps
        self.gpuTemps = gpuTemps
        self.socPeakTemps = socPeakTemps
        self.chassisTemps = chassisTemps
        self.batteryTemps = batteryTemps
        self.systemPowerW = systemPowerW
        self.sensorCount = sensorCount
        self.pollDurationMs = pollDurationMs
    }
}

/// Non-root `AppleSMC` reader using the C ABI 80-byte `SMCKeyData` struct.
public final class AppleSMCSensor: @unchecked Sendable {
    /// Exact 80-byte C ABI layout for AppleSMC `SMCKeyData_t`.
    /// Explicit padding prevents Swift from packing subsequent fields into nested struct tail padding.
    public struct SMCKeyData {
        public struct Vers {
            public var major: UInt8 = 0
            public var minor: UInt8 = 0
            public var build: UInt8 = 0
            public var reserved: UInt8 = 0
            public var release: UInt16 = 0
            public var pad: UInt16 = 0
            public init() {}
        }

        public struct PLimitData {
            public var version: UInt16 = 0
            public var length: UInt16 = 0
            public var cpuPLimit: UInt32 = 0
            public var gpuPLimit: UInt32 = 0
            public var memPLimit: UInt32 = 0
            public init() {}
        }

        public struct KeyInfoData {
            public var dataSize: UInt32 = 0
            public var dataType: UInt32 = 0
            public var dataAttributes: UInt8 = 0
            public var pad0: UInt8 = 0
            public var pad1: UInt8 = 0
            public var pad2: UInt8 = 0
            public init() {}
        }

        public var key: UInt32 = 0
        public var vers = Vers()
        public var pLimitData = PLimitData()
        public var keyInfo = KeyInfoData()
        public var result: UInt8 = 0
        public var status: UInt8 = 0
        public var data8: UInt8 = 0
        public var pad3: UInt8 = 0
        public var data32: UInt32 = 0
        public var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )

        public init() {}
    }

    public static let expectedStructStride = 80

    private enum Category {
        case cpuPCore
        case cpuECore
        case gpu
        case socPeak
        case chassis
        case battery
        case systemPower

        /// Keys only needed for Diagnostics views / reports (`Ts0P`, `Ts1P`, `TB0T`, `TB1T`, `TB2T`, `PSTR`).
        var isDiagnosticsOnly: Bool {
            switch self {
            case .chassis, .battery, .systemPower:
                return true
            case .cpuPCore, .cpuECore, .gpu, .socPeak:
                return false
            }
        }
    }

    private struct CachedKey {
        let name: String
        let fourCC: UInt32
        let dataType: UInt32
        let dataSize: UInt32
        let category: Category
    }

    private let lock = NSLock()
    private var connection: io_connect_t = 0
    private var cachedKeys: [CachedKey] = []

    public init?() {
        precondition(MemoryLayout<SMCKeyData>.stride == Self.expectedStructStride, "SMCKeyData must match 80-byte C ABI")

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS, conn != 0 else { return nil }
        self.connection = conn

        discoverAndCacheKeys()
        if cachedKeys.isEmpty {
            IOServiceClose(conn)
            self.connection = 0
            return nil
        }
    }

    deinit {
        lock.lock()
        let conn = connection
        connection = 0
        lock.unlock()
        if conn != 0 {
            IOServiceClose(conn)
        }
    }

    /// Reads cached SMC thermal sensors in a single thread-safe locked pass (~1–1.7ms on Apple Silicon).
    ///
    /// - Parameter includeDiagnosticsKeys: When `false` (default for routine cooling), skips diagnostics-only SMC keys
    ///   (`Ts0P`, `Ts1P`, `TB0T`, `TB1T`, `TB2T`, `PSTR`) to reduce SMC kernel traps.
    public func read(includeDiagnosticsKeys: Bool = false) -> AppleSMCReadings? {
        lock.lock()
        defer { lock.unlock() }

        guard connection != 0, !cachedKeys.isEmpty else { return nil }

        let start = CFAbsoluteTimeGetCurrent()
        var pCores: [Double] = []
        var eCores: [Double] = []
        var gpus: [Double] = []
        var socPeaks: [Double] = []
        var chassis: [Double] = []
        var batteries: [Double] = []
        var powerW: Double?
        var validCount = 0

        for entry in cachedKeys {
            if !includeDiagnosticsKeys && entry.category.isDiagnosticsOnly {
                continue
            }
            guard let bytes = readRawBytes(fourCC: entry.fourCC, dataSize: entry.dataSize) else {
                continue
            }
            if entry.category == .systemPower {
                if let watts = Self.decodeValue(dataType: entry.dataType, bytes: bytes),
                   watts.isFinite, watts >= 0.0, watts <= 250.0 {
                    powerW = watts
                }
                continue
            }

            guard let temp = Self.decodeValue(dataType: entry.dataType, bytes: bytes),
                  Self.isValidTemperature(temp) else {
                continue
            }

            validCount += 1
            switch entry.category {
            case .cpuPCore:
                pCores.append(temp)
            case .cpuECore:
                eCores.append(temp)
            case .gpu:
                gpus.append(temp)
            case .socPeak:
                socPeaks.append(temp)
            case .chassis:
                chassis.append(temp)
            case .battery:
                batteries.append(temp)
            case .systemPower:
                break
            }
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        guard validCount > 0 else { return nil }

        return AppleSMCReadings(
            cpuPCoreTemps: pCores,
            cpuECoreTemps: eCores,
            gpuTemps: gpus,
            socPeakTemps: socPeaks,
            chassisTemps: chassis,
            batteryTemps: batteries,
            systemPowerW: powerW,
            sensorCount: validCount,
            pollDurationMs: elapsedMs
        )
    }

    internal var _testDiagnosticsKeyCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return cachedKeys.filter(\.category.isDiagnosticsOnly).count
    }

    internal static func _testIsDiagnosticsOnlyKey(_ keyName: String) -> Bool {
        categorize(keyName: keyName)?.isDiagnosticsOnly ?? false
    }

    // MARK: - Key Discovery & Categorization

    private func discoverAndCacheKeys() {
        guard let keyCountInfo = queryKeyInfo(fourCC: Self.fourCC("#KEY")),
              let countBytes = readRawBytes(fourCC: Self.fourCC("#KEY"), dataSize: keyCountInfo.dataSize),
              countBytes.count == 4 else {
            return
        }

        let totalKeys = (UInt32(countBytes[0]) << 24)
            | (UInt32(countBytes[1]) << 16)
            | (UInt32(countBytes[2]) << 8)
            | UInt32(countBytes[3])

        let supportedTypes: Set<UInt32> = [
            Self.fourCC("flt "),
            Self.fourCC("sp78"),
            Self.fourCC("ioft")
        ]

        var discovered: [CachedKey] = []
        for idx in 0..<totalKeys {
            var inp = SMCKeyData()
            var out = SMCKeyData()
            inp.data8 = 8 // kSMCGetKeyFromIndex
            inp.data32 = idx
            guard callSMC(&inp, &out) == KERN_SUCCESS, out.result == 0 else { continue }

            let name = Self.unFourCC(out.key)
            guard let category = Self.categorize(keyName: name) else { continue }
            guard let info = queryKeyInfo(fourCC: out.key),
                  supportedTypes.contains(info.dataType) else {
                continue
            }

            if category != .systemPower {
                guard let initialBytes = readRawBytes(fourCC: out.key, dataSize: info.dataSize),
                      let initialTemp = Self.decodeValue(dataType: info.dataType, bytes: initialBytes),
                      Self.isValidTemperature(initialTemp) else {
                    continue
                }
            }

            discovered.append(CachedKey(
                name: name,
                fourCC: out.key,
                dataType: info.dataType,
                dataSize: info.dataSize,
                category: category
            ))
        }

        self.cachedKeys = discovered
    }

    private static func categorize(keyName: String) -> Category? {
        if keyName == "PSTR" {
            return .systemPower
        }
        // Case-sensitive prefixes: on Apple M4, lowercase `Tg*` are GPU dies while uppercase `TG*` are battery gas-gauge zones.
        if keyName.hasPrefix("Tp") {
            return .cpuPCore
        }
        if keyName.hasPrefix("Te") {
            return .cpuECore
        }
        if keyName.hasPrefix("Tg") {
            return .gpu
        }
        if keyName == "TCMz" || keyName == "TCMb" || keyName.hasPrefix("TVh") || keyName.hasPrefix("TVm") {
            return .socPeak
        }
        if keyName == "Ts0P" || keyName == "Ts1P" {
            return .chassis
        }
        if keyName == "TB0T" || keyName == "TB1T" || keyName == "TB2T" {
            return .battery
        }
        return nil
    }

    private static func isValidTemperature(_ temp: Double) -> Bool {
        // Strictly reject negative sentinel thermistors (-21.84°C), disconnected 0.0°C/5.0°C constants, and corrupt values.
        temp.isFinite && temp > 10.0 && temp < 115.0
    }

    // MARK: - Low-Level SMC IOKit Helpers

    private func queryKeyInfo(fourCC: UInt32) -> (dataSize: UInt32, dataType: UInt32)? {
        var inp = SMCKeyData()
        var out = SMCKeyData()
        inp.key = fourCC
        inp.data8 = 9 // kSMCGetKeyInfo
        guard callSMC(&inp, &out) == KERN_SUCCESS, out.result == 0, out.keyInfo.dataSize > 0 else {
            return nil
        }
        return (out.keyInfo.dataSize, out.keyInfo.dataType)
    }

    private func readRawBytes(fourCC: UInt32, dataSize: UInt32) -> [UInt8]? {
        var inp = SMCKeyData()
        var out = SMCKeyData()
        inp.key = fourCC
        inp.keyInfo.dataSize = dataSize
        inp.data8 = 5 // kSMCReadKey
        guard callSMC(&inp, &out) == KERN_SUCCESS, out.result == 0 else {
            return nil
        }

        let count = min(Int(dataSize), 32)
        return withUnsafeBytes(of: out.bytes) { rawBuffer in
            Array(rawBuffer.prefix(count))
        }
    }

    private func callSMC(_ input: inout SMCKeyData, _ output: inout SMCKeyData) -> kern_return_t {
        var outputSize = MemoryLayout<SMCKeyData>.stride
        return IOConnectCallStructMethod(
            connection,
            2, // kSMCHandleYPCEvent
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outputSize
        )
    }

    internal static func decodeValue(dataType: UInt32, bytes: [UInt8]) -> Double? {
        switch dataType {
        case fourCC("flt "):
            guard bytes.count == 4 else { return nil }
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            return Double(Float(bitPattern: bits))
        case fourCC("sp78"):
            guard bytes.count == 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case fourCC("ioft"):
            guard bytes.count == 8 else { return nil }
            let unsignedBits = bytes.enumerated().reduce(UInt64(0)) { partial, elem in
                partial | (UInt64(elem.element) << (elem.offset * 8))
            }
            let signedFixed = Int64(bitPattern: unsignedBits)
            return Double(signedFixed) / 65536.0
        default:
            return nil
        }
    }

    internal static func fourCC(_ str: String) -> UInt32 {
        str.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    internal static func unFourCC(_ value: UInt32) -> String {
        let bytes = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", value)
    }
}
