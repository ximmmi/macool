import Foundation

/// Behavior when Mac temperature is below the active curve threshold or during condensation recovery.
public enum IdleBehavior: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case keepAlive4W
    case strictCondensationStop
    case fullStop

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keepAlive4W: return "极静常转 (4W)"
        case .strictCondensationStop: return "防潮暂停"
        case .fullStop: return "低温停机"
        }
    }

    public var subtitle: String {
        switch self {
        case .keepAlive4W:
            return "开关开启时风扇与灯效常亮（闲置 0档 4W）；冷板低于 15°C 时转 1–2W 柔风回温"
        case .strictCondensationStop:
            return "闲置保持 0档 4W 微风；若高湿底线 ≥15°C 仍触底则短时暂停，回温后自动恢复"
        case .fullStop:
            return "Mac 低温闲置时先退坡再彻底停转并熄灯"
        }
    }
}

/// Discrete cooling stages for RedMagic Cooler 8 Pro closed-loop control.
public enum CoolingStage: Int, CaseIterable, Comparable, Sendable, Codable {
    case off = 0
    case breezeWarmup = 1 // 0x1018=0x01 when cold plate < 15°C: 1-2W fan-only warming, ~3360 RPM, RGB ON
    case s0 = 2           // Gear 0 (0x28, ~4W, ~3390 RPM)
    case s1 = 3           // Gear 1 (0x2E, ~9W, ~3550 RPM)
    case s2 = 4           // Gear 2 (0x34, ~16W, ~4050 RPM)
    case s3 = 5           // Gear 3 (0x3A, ~23W, ~4200 RPM)
    case s4 = 6           // Gear 4 (0x40, ~27W, ~4550 RPM)
    case s5 = 7           // Gear 6 (0x48, ~29W, ~4980 RPM)
    case s6 = 8           // Gear 8 (0x50, ~31-32W, ~5460 RPM)
    case turboDiablo = 9  // Diablo (0x1017 = 0x01, ~37W, ~6550 RPM)
    case firmwareAI = 10  // User-selected Firmware AI PID mode (0x1018 = 0x01)

    public static func < (lhs: CoolingStage, rhs: CoolingStage) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The 8 editable stages exposed in the thermal curve editor.
    public static var activeStages: [CoolingStage] {
        [.s0, .s1, .s2, .s3, .s4, .s5, .s6, .turboDiablo]
    }

    /// Corresponding 8 Pro gear index (`0...8`) when in a manual-gear stage.
    public var gearNumber: Int? {
        switch self {
        case .off, .breezeWarmup, .firmwareAI: return nil
        case .s0: return 0
        case .s1: return 1
        case .s2: return 2
        case .s3: return 3
        case .s4: return 4
        case .s5: return 6
        case .s6: return 8
        case .turboDiablo: return 8
        }
    }

    public var isDiablo: Bool {
        self == .turboDiablo
    }

    public var isFirmwareAI: Bool {
        self == .breezeWarmup || self == .firmwareAI
    }

    public var displayName: String {
        switch self {
        case .off: return "待机关闭"
        case .breezeWarmup: return "柔风回温 (1–2W)"
        case .s0: return "0档 · 4W (极静微冷)"
        case .s1: return "1档 · 9W"
        case .s2: return "2档 · 16W"
        case .s3: return "3档 · 23W"
        case .s4: return "4档 · 27W"
        case .s5: return "6档 · 29W"
        case .s6: return "8档 · 32W"
        case .turboDiablo: return "破坏神超频 (37W)"
        case .firmwareAI: return "固件 AI 恒温"
        }
    }

    public var nominalWatts: Int {
        switch self {
        case .off: return 0
        case .breezeWarmup: return 2
        case .s0: return 4
        case .s1: return 9
        case .s2: return 16
        case .s3: return 23
        case .s4: return 27
        case .s5: return 29
        case .s6: return 32
        case .turboDiablo: return 37
        case .firmwareAI: return 15
        }
    }

    /// Normalized power tier (`0...7`) passed to `DewPointGuard` for caution/minimum checks.
    internal var guardTierIndex: Int {
        switch self {
        case .off: return 0
        case .breezeWarmup, .s0, .s1, .firmwareAI: return 1
        case .s2: return 2
        case .s3: return 3
        case .s4: return 4
        case .s5: return 5
        case .s6: return 6
        case .turboDiablo: return 7
        }
    }

    internal static func fromGear(_ gear: Int) -> CoolingStage {
        switch gear {
        case ..<0: return .off
        case 0: return .s0
        case 1: return .s1
        case 2: return .s2
        case 3: return .s3
        case 4, 5: return .s4
        case 6, 7: return .s5
        default: return .s6
        }
    }
}

/// Preset profiles for the customizable Mac-to-Cooler thermal curve.
public enum CurvePreset: String, CaseIterable, Codable, Equatable, Hashable, Sendable, Identifiable {
    case balanced
    case quiet
    case performance
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .balanced: return "静音均衡"
        case .quiet: return "超静音节能"
        case .performance: return "性能激进"
        case .custom: return "自定义"
        }
    }
}

/// Single breakpoint mapping a Mac trigger temperature (°C) to an 8 Pro gear (`0...8`) or Diablo turbo.
public struct ThermalCurvePoint: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: Int { stage.rawValue }
    public let stage: CoolingStage
    public var triggerTempC: Double
    public var gear: Int
    public var isDiablo: Bool

    public init(stage: CoolingStage, triggerTempC: Double, gear: Int, isDiablo: Bool = false) {
        self.stage = stage
        self.triggerTempC = triggerTempC
        self.gear = gear
        self.isDiablo = isDiablo || (stage == .turboDiablo)
    }
}

/// Fully customizable closed-loop thermal curve and timing parameters.
public struct ThermalCurveConfig: Equatable, Codable, Sendable {
    public static let minTriggerTempC: Double = 35.0
    public static let maxTriggerTempC: Double = 100.0
    public static let minStageSpacingC: Double = 2.0

    public var preset: CurvePreset
    public var points: [ThermalCurvePoint]
    public var hysteresisC: Double
    public var minimumDwellSeconds: TimeInterval
    public var stepUpDebounceSeconds: TimeInterval
    public var stepDownDebounceSeconds: TimeInterval
    public var soakBackSeconds: TimeInterval
    public var emaAlpha: Double
    public var metricMode: ThermalMetricMode
    public var allowDiablo: Bool

    public static let balanced = ThermalCurveConfig.preset(.balanced)
    public static let quiet = ThermalCurveConfig.preset(.quiet)
    public static let performance = ThermalCurveConfig.preset(.performance)

    public init(
        preset: CurvePreset = .balanced,
        points: [ThermalCurvePoint],
        hysteresisC: Double = 5.0,
        minimumDwellSeconds: TimeInterval = 25.0,
        stepUpDebounceSeconds: TimeInterval = 4.0,
        stepDownDebounceSeconds: TimeInterval = 10.0,
        soakBackSeconds: TimeInterval = 25.0,
        emaAlpha: Double = 0.15,
        metricMode: ThermalMetricMode = .composite,
        allowDiablo: Bool = false
    ) {
        self.preset = preset
        self.points = points
        self.hysteresisC = hysteresisC
        self.minimumDwellSeconds = minimumDwellSeconds
        self.stepUpDebounceSeconds = stepUpDebounceSeconds
        self.stepDownDebounceSeconds = stepDownDebounceSeconds
        self.soakBackSeconds = soakBackSeconds
        self.emaAlpha = emaAlpha
        self.metricMode = metricMode
        self.allowDiablo = allowDiablo
    }

    public static func preset(_ preset: CurvePreset) -> ThermalCurveConfig {
        switch preset {
        case .balanced, .custom:
            return ThermalCurveConfig(
                preset: preset,
                points: [
                    ThermalCurvePoint(stage: .s0, triggerTempC: 50, gear: 0),
                    ThermalCurvePoint(stage: .s1, triggerTempC: 56, gear: 1),
                    ThermalCurvePoint(stage: .s2, triggerTempC: 63, gear: 2),
                    ThermalCurvePoint(stage: .s3, triggerTempC: 70, gear: 3),
                    ThermalCurvePoint(stage: .s4, triggerTempC: 76, gear: 4),
                    ThermalCurvePoint(stage: .s5, triggerTempC: 82, gear: 6),
                    ThermalCurvePoint(stage: .s6, triggerTempC: 87, gear: 8),
                    ThermalCurvePoint(stage: .turboDiablo, triggerTempC: 92, gear: 8, isDiablo: true)
                ],
                hysteresisC: 5.0,
                minimumDwellSeconds: 25.0,
                stepUpDebounceSeconds: 4.0,
                stepDownDebounceSeconds: 10.0,
                soakBackSeconds: 25.0,
                emaAlpha: 0.15,
                metricMode: .composite,
                allowDiablo: false
            )
        case .quiet:
            return ThermalCurveConfig(
                preset: .quiet,
                points: [
                    ThermalCurvePoint(stage: .s0, triggerTempC: 56, gear: 0),
                    ThermalCurvePoint(stage: .s1, triggerTempC: 62, gear: 1),
                    ThermalCurvePoint(stage: .s2, triggerTempC: 68, gear: 2),
                    ThermalCurvePoint(stage: .s3, triggerTempC: 74, gear: 3),
                    ThermalCurvePoint(stage: .s4, triggerTempC: 80, gear: 4),
                    ThermalCurvePoint(stage: .s5, triggerTempC: 85, gear: 6),
                    ThermalCurvePoint(stage: .s6, triggerTempC: 90, gear: 8),
                    ThermalCurvePoint(stage: .turboDiablo, triggerTempC: 95, gear: 8, isDiablo: true)
                ],
                hysteresisC: 6.0,
                minimumDwellSeconds: 30.0,
                stepUpDebounceSeconds: 6.0,
                stepDownDebounceSeconds: 12.0,
                soakBackSeconds: 25.0,
                emaAlpha: 0.12,
                metricMode: .composite,
                allowDiablo: false
            )
        case .performance:
            return ThermalCurveConfig(
                preset: .performance,
                points: [
                    ThermalCurvePoint(stage: .s0, triggerTempC: 44, gear: 0),
                    ThermalCurvePoint(stage: .s1, triggerTempC: 50, gear: 1),
                    ThermalCurvePoint(stage: .s2, triggerTempC: 56, gear: 2),
                    ThermalCurvePoint(stage: .s3, triggerTempC: 62, gear: 3),
                    ThermalCurvePoint(stage: .s4, triggerTempC: 68, gear: 4),
                    ThermalCurvePoint(stage: .s5, triggerTempC: 74, gear: 6),
                    ThermalCurvePoint(stage: .s6, triggerTempC: 80, gear: 8),
                    ThermalCurvePoint(stage: .turboDiablo, triggerTempC: 86, gear: 8, isDiablo: true)
                ],
                hysteresisC: 4.0,
                minimumDwellSeconds: 20.0,
                stepUpDebounceSeconds: 3.0,
                stepDownDebounceSeconds: 10.0,
                soakBackSeconds: 25.0,
                emaAlpha: 0.20,
                metricMode: .maxCpuGpu,
                allowDiablo: true
            )
        }
    }

    /// Returns a sanitized config with clamped timings, synthesized `.s0` if missing from older 7-point configs,
    /// `0...8` gear clamping, and strictly monotonic ascending triggers (>= 2°C spacing).
    public func validated() -> ThermalCurveConfig {
        let fallback = ThermalCurveConfig.balanced
        var byStage: [CoolingStage: ThermalCurvePoint] = [:]
        for p in fallback.points {
            byStage[p.stage] = p
        }
        var hasExplicitS0 = false
        for p in points where CoolingStage.activeStages.contains(p.stage) {
            if p.stage == .s0 { hasExplicitS0 = true }
            let safeGear = min(max(p.gear, 0), 8)
            byStage[p.stage] = ThermalCurvePoint(
                stage: p.stage,
                triggerTempC: p.triggerTempC,
                gear: p.stage == .turboDiablo ? 8 : safeGear,
                isDiablo: p.stage == .turboDiablo
            )
        }
        // Backward compatibility: if upgrading a saved 7-point config that lacked .s0, anchor .s0 6°C below .s1
        if !hasExplicitS0, let s1 = byStage[.s1] {
            byStage[.s0] = ThermalCurvePoint(
                stage: .s0,
                triggerTempC: max(Self.minTriggerTempC, s1.triggerTempC - 6.0),
                gear: 0
            )
        }

        var ordered = CoolingStage.activeStages.compactMap { byStage[$0] }
        for i in ordered.indices {
            var temp = min(max(ordered[i].triggerTempC, Self.minTriggerTempC), Self.maxTriggerTempC)
            if i > 0 {
                temp = max(temp, ordered[i - 1].triggerTempC + Self.minStageSpacingC)
            }
            ordered[i].triggerTempC = temp
        }
        if let lastIdx = ordered.indices.last {
            ordered[lastIdx].triggerTempC = min(ordered[lastIdx].triggerTempC, Self.maxTriggerTempC)
            for i in stride(from: lastIdx - 1, through: 0, by: -1) {
                ordered[i].triggerTempC = min(
                    ordered[i].triggerTempC,
                    ordered[i + 1].triggerTempC - Self.minStageSpacingC
                )
            }
        }

        return ThermalCurveConfig(
            preset: preset,
            points: ordered,
            hysteresisC: min(max(hysteresisC, 2.0), 12.0),
            minimumDwellSeconds: min(max(minimumDwellSeconds, 5.0), 120.0),
            stepUpDebounceSeconds: min(max(stepUpDebounceSeconds, 0.0), 30.0),
            stepDownDebounceSeconds: min(max(stepDownDebounceSeconds, 0.0), 60.0),
            soakBackSeconds: min(max(soakBackSeconds, 0.0), 60.0),
            emaAlpha: min(max(emaAlpha, 0.05), 0.5),
            metricMode: metricMode,
            allowDiablo: allowDiablo
        )
    }

    public func point(for stage: CoolingStage) -> ThermalCurvePoint? {
        points.first { $0.stage == stage }
    }

    public func stepUpThresholdC(for stage: CoolingStage) -> Double {
        point(for: stage)?.triggerTempC ?? 100.0
    }

    public func stepDownThresholdC(for stage: CoolingStage) -> Double {
        guard CoolingStage.activeStages.contains(stage) else { return 0.0 }
        return stepUpThresholdC(for: stage) - hysteresisC
    }
}

/// Top-level user control mode.
public enum ControlMode: Equatable, Sendable, Codable {
    case auto
    case manual(gear: Int, diablo: Bool, enforceCondensationGuard: Bool)
    case firmwareAI
    case off
}

/// Input snapshot fed to `CoolingController` on each control tick.
public struct ControllerInput: Sendable {
    public let socEmaC: Double
    public let plateTempC: Double?
    public let currentWatts: Int?
    public let fanLimit: Int
    public let allowDiablo: Bool?
    public let subcoolingAlertActive: Bool
    public let antiCondensationEnabled: Bool
    public let idleBehavior: IdleBehavior
    public let preset: HumidityPreset
    public let dewPointConfig: DewPointConfig
    public let manualFloorOverrideC: Double?

    public init(
        socEmaC: Double,
        plateTempC: Double?,
        currentWatts: Int? = nil,
        fanLimit: Int = 8,
        allowDiablo: Bool? = nil,
        subcoolingAlertActive: Bool = false,
        antiCondensationEnabled: Bool = true,
        idleBehavior: IdleBehavior = .keepAlive4W,
        preset: HumidityPreset = .conservative21,
        dewPointConfig: DewPointConfig = .default,
        manualFloorOverrideC: Double? = nil
    ) {
        self.socEmaC = socEmaC
        self.plateTempC = plateTempC
        self.currentWatts = currentWatts
        self.fanLimit = max(0, min(8, fanLimit))
        self.allowDiablo = allowDiablo
        self.subcoolingAlertActive = subcoolingAlertActive
        self.antiCondensationEnabled = antiCondensationEnabled
        self.idleBehavior = idleBehavior
        self.preset = preset
        self.dewPointConfig = dewPointConfig
        self.manualFloorOverrideC = manualFloorOverrideC
    }
}

/// Deterministic command output produced by `CoolingController`.
public struct ControllerOutput: Sendable, Equatable {
    public let targetPowerOn: Bool
    public let targetGear: Int?
    public let targetDiablo: Bool
    public let targetFirmwareAI: Bool
    public let stage: CoolingStage
    public let dewPointEvaluation: DewPointEvaluation
    public let isSoakBackCooldownActive: Bool
    public let isUserPaused: Bool
    public let statusSummary: String

    public init(
        targetPowerOn: Bool,
        targetGear: Int?,
        targetDiablo: Bool,
        targetFirmwareAI: Bool = false,
        stage: CoolingStage,
        dewPointEvaluation: DewPointEvaluation,
        isSoakBackCooldownActive: Bool,
        isUserPaused: Bool,
        statusSummary: String
    ) {
        self.targetPowerOn = targetPowerOn
        self.targetGear = targetGear
        self.targetDiablo = targetDiablo
        self.targetFirmwareAI = targetFirmwareAI
        self.stage = stage
        self.dewPointEvaluation = dewPointEvaluation
        self.isSoakBackCooldownActive = isSoakBackCooldownActive
        self.isUserPaused = isUserPaused
        self.statusSummary = statusSummary
    }
}

/// Deterministic dual-loop closed-loop controller (outer customizable 9-gear curve + hysteresis + dwell + soak-back; inner dew-point safety clamp).
public final class CoolingController {
    public static let condensationStepSpacingSeconds: TimeInterval = 10.0
    /// Empirical 0x1018=01 firmware AI target ceiling (~15–16°C); below 15°C firmware AI drops TEC to 1–2W fan-only warming.
    public static let firmwareAIFanOnlyRewarmCeilingC: Double = 15.0
    public static let firmwareAIWarmupTripwireWatts: Int = 5

    private enum PendingDirection {
        case up
        case down
    }

    public private(set) var mode: ControlMode = .auto
    public private(set) var curveConfig: ThermalCurveConfig
    public private(set) var currentStage: CoolingStage = .off
    public private(set) var isUserPaused: Bool = false

    private var dewPointGuard = DewPointGuard()
    private var lastTransitionAt: Date?
    private var pendingDirection: PendingDirection?
    private var pendingSince: Date?
    private var soakBackStartedAt: Date?
    private var lastCondensationActionAt: Date?
    private var manualGearCap: Int?
    private var manualBreezeWarmup: Bool = false

    public init(
        initialMode: ControlMode = .auto,
        curveConfig: ThermalCurveConfig = .balanced
    ) {
        self.mode = initialMode
        self.curveConfig = curveConfig.validated()
    }

    public func updateCurveConfig(_ config: ThermalCurveConfig) {
        self.curveConfig = config.validated()
    }

    public func setMode(_ newMode: ControlMode) {
        let changed = (mode != newMode)
        mode = newMode
        isUserPaused = false
        if changed {
            pendingDirection = nil
            pendingSince = nil
            soakBackStartedAt = nil
            manualGearCap = nil
            manualBreezeWarmup = false
            lastCondensationActionAt = nil
            if newMode == .off {
                currentStage = .off
                lastTransitionAt = nil
            }
        }
    }

    /// Call when `0x1015` reports `05 7F 00 00` unexpectedly (user pressed the cooler's physical button).
    public func notifyHardwareButtonStopped() {
        isUserPaused = true
        currentStage = .off
        soakBackStartedAt = nil
        manualBreezeWarmup = false
        pendingDirection = nil
        pendingSince = nil
    }

    public func resumeFromUserPause() {
        isUserPaused = false
        pendingDirection = nil
        pendingSince = nil
    }

    /// Immediately forces hard OFF (`0x1011 = 0x03`), bypassing soak-back and idle keep-alive (for Mac sleep, quit, or emergency stop).
    public func emergencyStop(now: Date = Date()) -> ControllerOutput {
        currentStage = .off
        soakBackStartedAt = nil
        manualBreezeWarmup = false
        pendingDirection = nil
        pendingSince = nil
        lastTransitionAt = now
        let eval = dewPointGuard.evaluate(
            plateTempC: nil,
            currentStageIndex: 0,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: now
        )
        return ControllerOutput(
            targetPowerOn: false,
            targetGear: nil,
            targetDiablo: false,
            targetFirmwareAI: false,
            stage: .off,
            dewPointEvaluation: eval,
            isSoakBackCooldownActive: false,
            isUserPaused: isUserPaused,
            statusSummary: "紧急停机"
        )
    }

    /// Advances the dual-loop state machine by one tick using explicit `now` for deterministic control & testing.
    public func step(input: ControllerInput, now: Date = Date()) -> ControllerOutput {
        let eval: DewPointEvaluation
        if input.antiCondensationEnabled {
            eval = dewPointGuard.evaluate(
                plateTempC: input.plateTempC,
                currentStageIndex: currentStage.guardTierIndex,
                subcoolingAlertActive: input.subcoolingAlertActive,
                preset: input.preset,
                config: input.dewPointConfig,
                manualFloorOverrideC: input.manualFloorOverrideC,
                now: now
            )
        } else {
            dewPointGuard.resetLockout()
            manualGearCap = nil
            manualBreezeWarmup = false
            let floorInfo = DewPointGuard.effectiveFloor(
                preset: input.preset,
                config: input.dewPointConfig,
                manualFloorOverrideC: input.manualFloorOverrideC
            )
            eval = DewPointEvaluation(
                zone: .normal,
                dewPointC: floorInfo.dewPointC,
                effectiveFloorC: floorInfo.floorC,
                marginC: input.plateTempC.map { $0 - floorInfo.floorC },
                floorWarning: floorInfo.warning,
                blockStepUp: false,
                forceDropOneStep: false,
                forceOffAtMinimum: false,
                lockoutRemainingSeconds: 0
            )
        }

        if isUserPaused {
            currentStage = .off
            soakBackStartedAt = nil
            return makeOutput(
                gearOverride: nil,
                diabloOverride: false,
                firmwareAIOverride: false,
                eval: eval,
                summary: "物理按键已暂停"
            )
        }

        switch mode {
        case .off:
            currentStage = .off
            soakBackStartedAt = nil
            return makeOutput(
                gearOverride: nil,
                diabloOverride: false,
                firmwareAIOverride: false,
                eval: eval,
                summary: "已关闭"
            )

        case .firmwareAI:
            currentStage = .firmwareAI
            soakBackStartedAt = nil
            return makeOutput(
                gearOverride: nil,
                diabloOverride: false,
                firmwareAIOverride: true,
                eval: eval,
                summary: "固件 AI 恒温中"
            )

        case let .manual(gear, diablo, enforceCondensationGuard):
            return stepManual(
                requestedGear: gear,
                requestedDiablo: diablo,
                enforceGuard: enforceCondensationGuard,
                input: input,
                eval: eval,
                now: now
            )

        case .auto:
            return stepAuto(input: input, eval: eval, now: now)
        }
    }

    // MARK: - Manual Mode

    private func stepManual(
        requestedGear: Int,
        requestedDiablo: Bool,
        enforceGuard: Bool,
        input: ControllerInput,
        eval: DewPointEvaluation,
        now: Date
    ) -> ControllerOutput {
        soakBackStartedAt = nil

        let clampedLimit = max(0, min(8, input.fanLimit))
        let effectiveDiablo = requestedDiablo && clampedLimit >= 8
        let targetGear = min(max(requestedGear, 0), clampedLimit)

        if !enforceGuard || !input.antiCondensationEnabled {
            manualGearCap = nil
            manualBreezeWarmup = false
            currentStage = effectiveDiablo ? .turboDiablo : CoolingStage.fromGear(targetGear)
            return makeOutput(
                gearOverride: effectiveDiablo ? 8 : targetGear,
                diabloOverride: effectiveDiablo,
                firmwareAIOverride: false,
                eval: eval,
                summary: effectiveDiablo ? "手动 · 破坏神 37W" : "手动 · \(targetGear)档"
            )
        }

        if eval.zone == .trip {
            if manualBreezeWarmup {
                if !canUseBreezeWarmup(input: input) {
                    manualBreezeWarmup = false
                    return manualFloorReachedOutput(input: input, eval: eval)
                }
                currentStage = .breezeWarmup
                return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: true, eval: eval, summary: "防结露柔风回温中 (1–2W)")
            }

            if canActForCondensation(now: now) {
                let currentGearNow = (currentStage == .off || currentStage == .firmwareAI) ? targetGear : (manualGearCap ?? targetGear)
                if currentGearNow <= 0 {
                    if canUseBreezeWarmup(input: input) && input.idleBehavior != .fullStop {
                        manualBreezeWarmup = true
                        manualGearCap = 0
                        currentStage = .breezeWarmup
                    } else {
                        manualBreezeWarmup = false
                        manualGearCap = (input.idleBehavior == .keepAlive4W) ? 0 : -1
                        currentStage = (input.idleBehavior == .keepAlive4W) ? .s0 : .off
                    }
                } else {
                    let nextGear = currentGearNow - 1
                    manualGearCap = nextGear
                    currentStage = CoolingStage.fromGear(nextGear)
                }
                lastCondensationActionAt = now
            }

            if manualBreezeWarmup {
                return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: true, eval: eval, summary: "防结露柔风回温中 (1–2W)")
            }
            if manualGearCap == -1 || currentStage == .off {
                return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露暂停等待回温")
            }
            let capped = manualGearCap ?? targetGear
            return makeOutput(gearOverride: capped, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露降档至 \(capped)档")
        }

        if eval.zone == .cooldownLockout {
            if manualBreezeWarmup {
                if canUseBreezeWarmup(input: input) {
                    currentStage = .breezeWarmup
                    return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: true, eval: eval, summary: "防结露柔风回温中 (1–2W)")
                } else {
                    manualBreezeWarmup = false
                    return manualFloorReachedOutput(input: input, eval: eval)
                }
            }
            if let cap = manualGearCap {
                if cap < 0 {
                    currentStage = .off
                    return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露锁定回温中")
                }
                let finalGear = min(targetGear, cap)
                currentStage = CoolingStage.fromGear(finalGear)
                return makeOutput(gearOverride: finalGear, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露限幅 · \(finalGear)档")
            }
        } else if eval.zone == .caution {
            manualBreezeWarmup = false
            if eval.forceDropOneStep && canActForCondensation(now: now) {
                let baseGear = manualGearCap ?? targetGear
                let nextGear = max(0, baseGear - 1)
                manualGearCap = nextGear
                lastCondensationActionAt = now
            }
            let capped = min(targetGear, manualGearCap ?? targetGear)
            currentStage = CoolingStage.fromGear(capped)
            return makeOutput(gearOverride: capped, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "接近露点警戒 · \(capped)档")
        } else {
            manualGearCap = nil
            manualBreezeWarmup = false
        }

        currentStage = effectiveDiablo ? .turboDiablo : CoolingStage.fromGear(targetGear)
        return makeOutput(
            gearOverride: effectiveDiablo ? 8 : targetGear,
            diabloOverride: effectiveDiablo,
            firmwareAIOverride: false,
            eval: eval,
            summary: effectiveDiablo ? "手动 · 破坏神 37W" : "手动 · \(targetGear)档"
        )
    }

    private func manualFloorReachedOutput(input: ControllerInput, eval: DewPointEvaluation) -> ControllerOutput {
        if input.idleBehavior == .keepAlive4W {
            manualGearCap = 0
            currentStage = .s0
            return makeOutput(gearOverride: 0, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露限制 · 0档 4W 保底")
        } else {
            manualGearCap = -1
            currentStage = .off
            return makeOutput(gearOverride: nil, diabloOverride: false, firmwareAIOverride: false, eval: eval, summary: "防结露暂停等待回温")
        }
    }

    // MARK: - Auto Mode

    private func stepAuto(
        input: ControllerInput,
        eval: DewPointEvaluation,
        now: Date
    ) -> ControllerOutput {
        let diabloAllowed = input.allowDiablo ?? curveConfig.allowDiablo
        let maxStage = maxAutoStage(fanLimit: input.fanLimit, allowDiablo: diabloAllowed)
        let idleRestingStage = restingStageForIdle(input.idleBehavior)

        // Normalize stage if switching from .firmwareAI mode into .auto
        if currentStage == .firmwareAI {
            currentStage = idleRestingStage
        }

        // 1. Hard PD fanLimit cap (immediate)
        if currentStage > maxStage {
            currentStage = max(idleRestingStage, maxStage)
            if maxStage < .s0 && input.idleBehavior == .fullStop {
                currentStage = .off
            }
            soakBackStartedAt = nil
            pendingDirection = nil
            pendingSince = nil
            lastTransitionAt = now
        }

        // 2. Inner-loop anti-condensation trip override (bypasses dwell, debounce, and soak-back)
        if eval.zone == .trip {
            soakBackStartedAt = nil
            pendingDirection = nil
            pendingSince = nil

            // Safety tripwire while in 1–2W firmware AI warmup: exit immediately if plate >= 15°C or watts > 5W
            if currentStage == .breezeWarmup {
                if !canUseBreezeWarmup(input: input) {
                    currentStage = (input.idleBehavior == .keepAlive4W) ? .s0 : .off
                    lastTransitionAt = now
                }
                let msg = currentStage == .breezeWarmup
                    ? "防结露柔风回温中 (1–2W)"
                    : (currentStage == .s0 ? "防结露限位 · 0档 4W 常转" : "防结露暂停等待回温")
                return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: msg)
            }

            if currentStage == .off {
                if input.idleBehavior == .keepAlive4W {
                    currentStage = canUseBreezeWarmup(input: input) ? .breezeWarmup : .s0
                    lastTransitionAt = now
                    let msg = currentStage == .breezeWarmup ? "防结露柔风回温中 (1–2W)" : "防结露限位 · 0档 4W"
                    return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: msg)
                }
                return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: "防结露暂停等待回温")
            }

            if canActForCondensation(now: now) {
                if currentStage <= .s0 {
                    if input.idleBehavior != .fullStop && canUseBreezeWarmup(input: input) {
                        currentStage = .breezeWarmup
                    } else if input.idleBehavior == .keepAlive4W {
                        currentStage = .s0
                    } else {
                        currentStage = .off
                    }
                } else {
                    currentStage = CoolingStage(rawValue: currentStage.rawValue - 1) ?? .s0
                }
                lastTransitionAt = now
                lastCondensationActionAt = now
            }

            let summary: String
            switch currentStage {
            case .off: summary = "防结露暂停等待回温"
            case .breezeWarmup: summary = "防结露柔风回温中 (1–2W)"
            case .s0: summary = "防结露限位 · 0档 4W"
            default: summary = "防结露降档 -> \(currentStage.displayName)"
            }
            return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: summary)
        }

        // During cooldownLockout, keep .breezeWarmup only while plate < 15°C & watts <= 5W; otherwise apply tripwire exit
        if currentStage == .breezeWarmup && eval.zone == .cooldownLockout {
            if !canUseBreezeWarmup(input: input) {
                currentStage = (input.idleBehavior == .keepAlive4W) ? .s0 : .off
                lastTransitionAt = now
            }
            let msg = currentStage == .breezeWarmup
                ? "防结露柔风回温中 (1–2W)"
                : (currentStage == .s0 ? "防结露锁定 · 0档 4W 常转" : "防结露回温锁定中")
            return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: msg)
        }

        // 3. Caution zone drop if >= S4
        if eval.zone == .caution && eval.forceDropOneStep && currentStage >= .s4 {
            if canActForCondensation(now: now) {
                currentStage = CoolingStage(rawValue: currentStage.rawValue - 1) ?? .s3
                lastTransitionAt = now
                lastCondensationActionAt = now
                pendingDirection = nil
                pendingSince = nil
            }
        }

        // 4. Outer-loop desired stage from EMA temperature with custom curve + hysteresis
        let desiredStage = desiredAutoStage(
            socEmaC: input.socEmaC,
            current: currentStage,
            maxAllowed: maxStage,
            idleRestingStage: idleRestingStage
        )

        // 5. Active soak-back cooldown handling (holds .s0 4W / 3390 RPM before settling to .off in .fullStop)
        if let soakStart = soakBackStartedAt {
            if desiredStage >= .s2 && !eval.blockStepUp {
                if recordPending(direction: .up, now: now, requiredDebounce: curveConfig.stepUpDebounceSeconds),
                   dwellSatisfied(now: now) {
                    soakBackStartedAt = nil
                    currentStage = desiredStage
                    lastTransitionAt = now
                    pendingDirection = nil
                    pendingSince = nil
                }
            } else if now.timeIntervalSince(soakStart) >= curveConfig.soakBackSeconds {
                soakBackStartedAt = nil
                currentStage = idleRestingStage
                lastTransitionAt = now
                pendingDirection = nil
                pendingSince = nil
            } else {
                currentStage = .s0
            }

            let summary = soakBackStartedAt != nil ? "退坡散余热中 (0档 \(Int(curveConfig.soakBackSeconds))s)" : nil
            return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: summary)
        }

        // 6. Normal outer-loop transition evaluation
        if desiredStage > currentStage {
            if eval.blockStepUp {
                pendingDirection = nil
                pendingSince = nil
            } else if currentStage < idleRestingStage && desiredStage == idleRestingStage {
                // Engage or restore idle keep-alive (0档 4W) immediately without 4s thermal spike debounce
                currentStage = idleRestingStage
                lastTransitionAt = now
                pendingDirection = nil
                pendingSince = nil
            } else if recordPending(direction: .up, now: now, requiredDebounce: curveConfig.stepUpDebounceSeconds),
                      dwellSatisfied(now: now) {
                currentStage = desiredStage
                lastTransitionAt = now
                pendingDirection = nil
                pendingSince = nil
            }
        } else if desiredStage < currentStage {
            if recordPending(direction: .down, now: now, requiredDebounce: curveConfig.stepDownDebounceSeconds),
               dwellSatisfied(now: now) {
                if desiredStage == .off && currentStage >= .s2 && curveConfig.soakBackSeconds > 0 {
                    currentStage = .s0
                    soakBackStartedAt = now
                    lastTransitionAt = now
                } else {
                    currentStage = desiredStage
                    lastTransitionAt = now
                }
                pendingDirection = nil
                pendingSince = nil
            }
        } else {
            pendingDirection = nil
            pendingSince = nil
        }

        let summary: String?
        if soakBackStartedAt != nil {
            summary = "退坡散余热中 (0档 \(Int(curveConfig.soakBackSeconds))s)"
        } else if currentStage == .s0 && input.idleBehavior != .fullStop && input.socEmaC < curveConfig.stepDownThresholdC(for: .s0) {
            summary = "极静常转保持 (0档 4W)"
        } else {
            summary = nil
        }
        return makeAutoOutput(eval: eval, fanLimit: input.fanLimit, customSummary: summary)
    }

    private func desiredAutoStage(
        socEmaC: Double,
        current: CoolingStage,
        maxAllowed: CoolingStage,
        idleRestingStage: CoolingStage
    ) -> CoolingStage {
        if maxAllowed < .s0 { return .off }

        for stage in CoolingStage.activeStages.reversed() where stage > current && stage <= maxAllowed {
            if socEmaC >= curveConfig.stepUpThresholdC(for: stage) {
                return stage
            }
        }

        // Recover from .off or .breezeWarmup back to idle resting stage (.s0) when lockout clears
        if current < idleRestingStage {
            return min(idleRestingStage, maxAllowed)
        }

        if current > idleRestingStage && socEmaC < curveConfig.stepDownThresholdC(for: current) {
            for stage in CoolingStage.activeStages.reversed() where stage < current && stage <= maxAllowed && stage >= idleRestingStage {
                if socEmaC >= curveConfig.stepDownThresholdC(for: stage) {
                    return stage
                }
            }
            return min(idleRestingStage, maxAllowed)
        }

        return min(current, maxAllowed)
    }

    private func restingStageForIdle(_ behavior: IdleBehavior) -> CoolingStage {
        switch behavior {
        case .keepAlive4W, .strictCondensationStop:
            // Verified on V8.4.7: 0x1018=01 ramps to 27W on warm plates (>15°C),
            // whereas 0档 (0x28) holds a deterministic quiet 4W / 3390 RPM with RGB continuously ON.
            return .s0
        case .fullStop:
            return .off
        }
    }

    private func canUseBreezeWarmup(input: ControllerInput) -> Bool {
        guard let plate = input.plateTempC, plate < Self.firmwareAIFanOnlyRewarmCeilingC else {
            return false
        }
        if let watts = input.currentWatts, watts > Self.firmwareAIWarmupTripwireWatts {
            return false
        }
        return true
    }

    private func resolvedGear(for stage: CoolingStage, fanLimit: Int) -> Int? {
        guard stage != .off, !stage.isFirmwareAI else { return nil }
        let rawGear = curveConfig.point(for: stage)?.gear ?? stage.gearNumber ?? 0
        return min(max(rawGear, 0), max(0, fanLimit))
    }

    private func maxAutoStage(fanLimit: Int, allowDiablo: Bool) -> CoolingStage {
        switch fanLimit {
        case ..<0: return .off
        case 0: return .s0
        case 1: return .s1
        case 2: return .s2
        case 3: return .s3
        case 4, 5: return .s4
        case 6, 7: return .s5
        default: return allowDiablo ? .turboDiablo : .s6
        }
    }

    private func recordPending(direction: PendingDirection, now: Date, requiredDebounce: TimeInterval) -> Bool {
        if pendingDirection != direction {
            pendingDirection = direction
            pendingSince = now
            return requiredDebounce <= 0
        }
        guard let since = pendingSince else {
            pendingSince = now
            return requiredDebounce <= 0
        }
        return now.timeIntervalSince(since) >= requiredDebounce
    }

    private func dwellSatisfied(now: Date) -> Bool {
        guard let last = lastTransitionAt else { return true }
        return now.timeIntervalSince(last) >= curveConfig.minimumDwellSeconds
    }

    private func canActForCondensation(now: Date) -> Bool {
        guard let last = lastCondensationActionAt else { return true }
        return now.timeIntervalSince(last) >= Self.condensationStepSpacingSeconds
    }

    private func makeAutoOutput(
        eval: DewPointEvaluation,
        fanLimit: Int,
        customSummary: String?
    ) -> ControllerOutput {
        makeOutput(
            gearOverride: resolvedGear(for: currentStage, fanLimit: fanLimit),
            diabloOverride: currentStage.isDiablo,
            firmwareAIOverride: currentStage.isFirmwareAI,
            eval: eval,
            summary: customSummary ?? currentStage.displayName
        )
    }

    private func makeOutput(
        gearOverride: Int?,
        diabloOverride: Bool,
        firmwareAIOverride: Bool,
        eval: DewPointEvaluation,
        summary: String
    ) -> ControllerOutput {
        let powerOn = (currentStage != .off) && (gearOverride != nil || diabloOverride || firmwareAIOverride)
        return ControllerOutput(
            targetPowerOn: powerOn,
            targetGear: powerOn && !firmwareAIOverride ? gearOverride : nil,
            targetDiablo: powerOn && diabloOverride,
            targetFirmwareAI: powerOn && firmwareAIOverride,
            stage: currentStage,
            dewPointEvaluation: eval,
            isSoakBackCooldownActive: soakBackStartedAt != nil,
            isUserPaused: isUserPaused,
            statusSummary: summary
        )
    }
}
