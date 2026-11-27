import Foundation

/// Selectable Mac thermal metric used to drive the closed-loop curve.
public enum ThermalMetricMode: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case composite
    case cpuPeak
    case gpuPeak
    case maxCpuGpu

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .composite: return "综合加权 (0.7×max + 0.3×E核)"
        case .cpuPeak: return "CPU 峰值"
        case .gpuPeak: return "GPU 峰值"
        case .maxCpuGpu: return "CPU/GPU 最大值"
        }
    }

    public var shortName: String {
        switch self {
        case .composite: return "综合加权"
        case .cpuPeak: return "CPU 峰值"
        case .gpuPeak: return "GPU 峰值"
        case .maxCpuGpu: return "CPU/GPU 最大"
        }
    }

    public func selectTemperature(cpuPeakC: Double, gpuPeakC: Double, cpuECoreMeanC: Double) -> Double {
        switch self {
        case .composite:
            return 0.7 * max(cpuPeakC, gpuPeakC) + 0.3 * cpuECoreMeanC
        case .cpuPeak:
            return cpuPeakC
        case .gpuPeak:
            return gpuPeakC
        case .maxCpuGpu:
            return max(cpuPeakC, gpuPeakC)
        }
    }
}

/// Active thermal telemetry source used by `ThermalMonitor`.
public enum ThermalSource: String, Sendable, Codable, Equatable {
    case appleSMC = "AppleSMC"
    case iohid = "IOHID"
    case thermalStateFallback = "ProcessInfo.thermalState"
}

/// Unified Mac thermal and power telemetry snapshot.
public struct ThermalSnapshot: Sendable, Equatable {
    public let cpuPeakC: Double
    public let cpuECoreMeanC: Double
    public let gpuPeakC: Double
    public let socCompositeRawC: Double
    public let socEmaC: Double
    public let activeMetricRawC: Double
    public let activeMetricEmaC: Double
    public let metricMode: ThermalMetricMode
    public let chassisC: Double?
    public let batteryC: Double?
    public let systemPowerW: Double?
    public let source: ThermalSource
    public let sensorCount: Int
    public let pollDurationMs: Double
    public let timestamp: Date

    public init(
        cpuPeakC: Double,
        cpuECoreMeanC: Double,
        gpuPeakC: Double,
        socCompositeRawC: Double,
        socEmaC: Double,
        activeMetricRawC: Double? = nil,
        activeMetricEmaC: Double? = nil,
        metricMode: ThermalMetricMode = .composite,
        chassisC: Double?,
        batteryC: Double?,
        systemPowerW: Double?,
        source: ThermalSource,
        sensorCount: Int,
        pollDurationMs: Double,
        timestamp: Date
    ) {
        self.cpuPeakC = cpuPeakC
        self.cpuECoreMeanC = cpuECoreMeanC
        self.gpuPeakC = gpuPeakC
        self.socCompositeRawC = socCompositeRawC
        self.socEmaC = socEmaC
        self.activeMetricRawC = activeMetricRawC ?? socCompositeRawC
        self.activeMetricEmaC = activeMetricEmaC ?? socEmaC
        self.metricMode = metricMode
        self.chassisC = chassisC
        self.batteryC = batteryC
        self.systemPowerW = systemPowerW
        self.source = source
        self.sensorCount = sensorCount
        self.pollDurationMs = pollDurationMs
        self.timestamp = timestamp
    }
}

/// Non-root Mac thermal monitor preferring `AppleSMC` with lazy `IOHIDEventSystemClient` and `ProcessInfo.thermalState` fallbacks.
public final class ThermalMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let smcSensor: AppleSMCSensor?
    private var hidSensor: IOHIDThermalSensor?
    private var didAttemptLazyHIDInit: Bool
    private var emaAlpha: Double
    private var metricMode: ThermalMetricMode
    private var previousCompositeEmaC: Double?
    private var previousActiveEmaC: Double?

    public init(emaAlpha: Double = 0.15, metricMode: ThermalMetricMode = .composite) {
        self.emaAlpha = min(max(emaAlpha, 0.01), 1.0)
        self.metricMode = metricMode
        let smc = AppleSMCSensor()
        self.smcSensor = smc
        if smc == nil {
            self.hidSensor = IOHIDThermalSensor()
            self.didAttemptLazyHIDInit = true
        } else {
            self.hidSensor = nil
            self.didAttemptLazyHIDInit = false
        }
    }

    internal var _testHasInitializedHIDSensor: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didAttemptLazyHIDInit
    }

    /// Updates EMA responsiveness and metric selection dynamically.
    public func updateConfiguration(metricMode: ThermalMetricMode, emaAlpha: Double) {
        lock.lock()
        let clampedAlpha = min(max(emaAlpha, 0.05), 0.5)
        if self.metricMode != metricMode {
            self.previousActiveEmaC = nil
        }
        self.metricMode = metricMode
        self.emaAlpha = clampedAlpha
        lock.unlock()
    }

    /// Resets the EMA filter state (e.g. after long Mac sleep so stale pre-sleep temperatures don't linger).
    public func resetEMA() {
        lock.lock()
        previousCompositeEmaC = nil
        previousActiveEmaC = nil
        lock.unlock()
    }

    /// Thread-safe thermal sample allowing callers to opt into diagnostics-only SMC keys (`Ts0P`, `Ts1P`, `TB0T`–`TB2T`, `PSTR`).
    public func sample(includeDiagnosticsKeys: Bool) -> ThermalSnapshot {
        sample(now: Date(), includeDiagnosticsKeys: includeDiagnosticsKeys)
    }

    /// Samples current Mac CPU/GPU/SoC temperatures (skipping diagnostics-only SMC keys) and updates EMA smoothing.
    public func sample(now: Date = Date()) -> ThermalSnapshot {
        sample(now: now, includeDiagnosticsKeys: false)
    }

    /// Thread-safe thermal sample with explicit timestamp and diagnostics-key control.
    public func sample(now: Date, includeDiagnosticsKeys: Bool) -> ThermalSnapshot {
        lock.lock()
        defer { lock.unlock() }

        if let smc = smcSensor?.read(includeDiagnosticsKeys: includeDiagnosticsKeys),
           let snapshot = makeSMCSnapshot(smc, now: now) {
            return snapshot
        }

        if !didAttemptLazyHIDInit {
            didAttemptLazyHIDInit = true
            hidSensor = IOHIDThermalSensor()
        }

        if let hid = hidSensor?.read(),
           let snapshot = makeHIDSnapshot(hid, now: now) {
            return snapshot
        }

        return makeThermalStateFallbackSnapshot(now: now)
    }

    private func makeSMCSnapshot(_ readings: AppleSMCReadings, now: Date) -> ThermalSnapshot? {
        let pPeak = readings.cpuPCoreTemps.max()
        let gPeak = readings.gpuTemps.max()
        let eMean = Self.mean(readings.cpuECoreTemps)
        let socPeak = readings.socPeakTemps.max()

        guard let resolvedCPU = pPeak ?? eMean ?? socPeak ?? gPeak else {
            return nil
        }
        let resolvedGPU = gPeak ?? pPeak ?? socPeak ?? resolvedCPU
        let resolvedECore = eMean ?? pPeak ?? socPeak ?? resolvedCPU

        let compositeRaw = ThermalMetricMode.composite.selectTemperature(
            cpuPeakC: resolvedCPU,
            gpuPeakC: resolvedGPU,
            cpuECoreMeanC: resolvedECore
        )
        let activeRaw = metricMode.selectTemperature(
            cpuPeakC: resolvedCPU,
            gpuPeakC: resolvedGPU,
            cpuECoreMeanC: resolvedECore
        )
        let compositeEma = updateCompositeEMA(with: compositeRaw)
        let activeEma = updateActiveEMA(with: activeRaw)

        return ThermalSnapshot(
            cpuPeakC: resolvedCPU,
            cpuECoreMeanC: resolvedECore,
            gpuPeakC: resolvedGPU,
            socCompositeRawC: compositeRaw,
            socEmaC: compositeEma,
            activeMetricRawC: activeRaw,
            activeMetricEmaC: activeEma,
            metricMode: metricMode,
            chassisC: Self.mean(readings.chassisTemps),
            batteryC: Self.mean(readings.batteryTemps),
            systemPowerW: readings.systemPowerW,
            source: .appleSMC,
            sensorCount: readings.sensorCount,
            pollDurationMs: readings.pollDurationMs,
            timestamp: now
        )
    }

    private func makeHIDSnapshot(_ readings: IOHIDReadings, now: Date) -> ThermalSnapshot? {
        let diePool = !readings.tdieTemps.isEmpty ? readings.tdieTemps : readings.tdevTemps
        guard let diePeak = diePool.max(), let dieMean = Self.mean(diePool) else {
            return nil
        }
        let compositeRaw = ThermalMetricMode.composite.selectTemperature(
            cpuPeakC: diePeak,
            gpuPeakC: diePeak,
            cpuECoreMeanC: dieMean
        )
        let activeRaw = metricMode.selectTemperature(
            cpuPeakC: diePeak,
            gpuPeakC: diePeak,
            cpuECoreMeanC: dieMean
        )
        let compositeEma = updateCompositeEMA(with: compositeRaw)
        let activeEma = updateActiveEMA(with: activeRaw)

        return ThermalSnapshot(
            cpuPeakC: diePeak,
            cpuECoreMeanC: dieMean,
            gpuPeakC: diePeak,
            socCompositeRawC: compositeRaw,
            socEmaC: compositeEma,
            activeMetricRawC: activeRaw,
            activeMetricEmaC: activeEma,
            metricMode: metricMode,
            chassisC: nil,
            batteryC: Self.mean(readings.batteryTemps),
            systemPowerW: nil,
            source: .iohid,
            sensorCount: readings.sensorCount,
            pollDurationMs: readings.pollDurationMs,
            timestamp: now
        )
    }

    private func makeThermalStateFallbackSnapshot(now: Date) -> ThermalSnapshot {
        let approxTemp: Double
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: approxTemp = 45.0
        case .fair: approxTemp = 62.0
        case .serious: approxTemp = 78.0
        case .critical: approxTemp = 92.0
        @unknown default: approxTemp = 60.0
        }
        let compositeEma = updateCompositeEMA(with: approxTemp)
        let activeEma = updateActiveEMA(with: approxTemp)
        return ThermalSnapshot(
            cpuPeakC: approxTemp,
            cpuECoreMeanC: approxTemp,
            gpuPeakC: approxTemp,
            socCompositeRawC: approxTemp,
            socEmaC: compositeEma,
            activeMetricRawC: approxTemp,
            activeMetricEmaC: activeEma,
            metricMode: metricMode,
            chassisC: nil,
            batteryC: nil,
            systemPowerW: nil,
            source: .thermalStateFallback,
            sensorCount: 0,
            pollDurationMs: 0.0,
            timestamp: now
        )
    }

    private func updateCompositeEMA(with raw: Double) -> Double {
        let next = previousCompositeEmaC.map { emaAlpha * raw + (1.0 - emaAlpha) * $0 } ?? raw
        previousCompositeEmaC = next
        return next
    }

    private func updateActiveEMA(with raw: Double) -> Double {
        let next = previousActiveEmaC.map { emaAlpha * raw + (1.0 - emaAlpha) * $0 } ?? raw
        previousActiveEmaC = next
        return next
    }

    private static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0.0, +) / Double(values.count)
    }
}
