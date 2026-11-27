import Foundation

/// Ambient humidity profile used to determine the condensation-safe cold-plate temperature floor.
public enum HumidityPreset: Equatable, Hashable, Sendable, Codable {
    case conservative21
    case dry
    case airConditioned
    case humidRainy
    case monsoon
    case custom(ambientC: Double, relativeHumidity: Double)

    public var id: String {
        switch self {
        case .conservative21: return "conservative21"
        case .dry: return "dry"
        case .airConditioned: return "airConditioned"
        case .humidRainy: return "humidRainy"
        case .monsoon: return "monsoon"
        case .custom: return "custom"
        }
    }

    public var displayName: String {
        switch self {
        case .conservative21: return "默认安全 21°C (无湿度计)"
        case .dry: return "干燥 22°C / 40%"
        case .airConditioned: return "空调房 25°C / 55%"
        case .humidRainy: return "阴雨潮湿 26°C / 75%"
        case .monsoon: return "极湿梅雨 28°C / 85%"
        case .custom: return "自定义温湿度"
        }
    }

    public var ambientAndHumidity: (ambientC: Double, relativeHumidity: Double)? {
        switch self {
        case .conservative21:
            return nil
        case .dry:
            return (22.0, 40.0)
        case .airConditioned:
            return (25.0, 55.0)
        case .humidRainy:
            return (26.0, 75.0)
        case .monsoon:
            return (28.0, 85.0)
        case let .custom(ambientC, relativeHumidity):
            return (ambientC, relativeHumidity)
        }
    }
}

/// User-customizable anti-condensation safety parameters.
public struct DewPointConfig: Equatable, Codable, Sendable {
    public var safetyMarginC: Double
    public var minimumFloorC: Double
    public var cautionBandC: Double
    public var lockoutRecoverySeconds: TimeInterval

    public static let `default` = DewPointConfig()

    public init(
        safetyMarginC: Double = 3.0,
        minimumFloorC: Double = 20.0,
        cautionBandC: Double = 2.5,
        lockoutRecoverySeconds: TimeInterval = 30.0
    ) {
        self.safetyMarginC = safetyMarginC
        self.minimumFloorC = minimumFloorC
        self.cautionBandC = cautionBandC
        self.lockoutRecoverySeconds = lockoutRecoverySeconds
    }

    public func validated() -> DewPointConfig {
        DewPointConfig(
            safetyMarginC: min(max(safetyMarginC, 1.0), 8.0),
            minimumFloorC: min(max(minimumFloorC, -5.0), 35.0),
            cautionBandC: min(max(cautionBandC, 0.5), 6.0),
            lockoutRecoverySeconds: min(max(lockoutRecoverySeconds, 5.0), 120.0)
        )
    }
}

/// Anti-condensation operating zone for the cooler's cold plate.
public enum CondensationZone: String, Sendable, Equatable, Codable {
    case normal
    case caution
    case trip
    case cooldownLockout
}

/// Result of evaluating the cooler cold-plate temperature against the active dew-point safety floor.
public struct DewPointEvaluation: Sendable, Equatable {
    public let zone: CondensationZone
    public let dewPointC: Double?
    public let effectiveFloorC: Double
    public let marginC: Double?
    public let floorWarning: String?
    public let blockStepUp: Bool
    public let forceDropOneStep: Bool
    public let forceOffAtMinimum: Bool
    public let lockoutRemainingSeconds: TimeInterval

    public init(
        zone: CondensationZone,
        dewPointC: Double?,
        effectiveFloorC: Double,
        marginC: Double?,
        floorWarning: String?,
        blockStepUp: Bool,
        forceDropOneStep: Bool,
        forceOffAtMinimum: Bool,
        lockoutRemainingSeconds: TimeInterval
    ) {
        self.zone = zone
        self.dewPointC = dewPointC
        self.effectiveFloorC = effectiveFloorC
        self.marginC = marginC
        self.floorWarning = floorWarning
        self.blockStepUp = blockStepUp
        self.forceDropOneStep = forceDropOneStep
        self.forceOffAtMinimum = forceOffAtMinimum
        self.lockoutRemainingSeconds = lockoutRemainingSeconds
    }
}

/// Magnus-Tetens dew-point calculator and stateful cold-plate anti-condensation inner guard.
public struct DewPointGuard: Sendable {
    public static let magnusA: Double = 17.625
    public static let magnusB: Double = 243.04
    public static let minimumAutoFloorC: Double = 20.0
    public static let conservativeFallbackFloorC: Double = 21.0
    public static let recoveryMarginAboveFloorC: Double = 3.0

    private var lockoutActive: Bool = false
    private var recoveryStartedAt: Date?

    public init() {}

    /// Computes dew point (°C) using the Magnus-Tetens approximation (a = 17.625, b = 243.04).
    public static func dewPointC(ambientC: Double, relativeHumidity: Double) -> Double {
        let clampedRH = min(max(relativeHumidity, 1.0), 100.0)
        let clampedAmbient = min(max(ambientC, -20.0), 60.0)
        let gamma = log(clampedRH / 100.0) + (magnusA * clampedAmbient) / (magnusB + clampedAmbient)
        return (magnusB * gamma) / (magnusA - gamma)
    }

    /// Computes the active cold-plate safety floor (°C), optional dew point, and any low-floor warning.
    public static func effectiveFloor(
        preset: HumidityPreset,
        config: DewPointConfig = .default,
        manualFloorOverrideC: Double? = nil
    ) -> (floorC: Double, dewPointC: Double?, warning: String?) {
        let cfg = config.validated()
        let computedDew: Double?
        if let pair = preset.ambientAndHumidity {
            computedDew = dewPointC(ambientC: pair.ambientC, relativeHumidity: pair.relativeHumidity)
        } else {
            computedDew = nil
        }

        if let manualOverride = manualFloorOverrideC {
            let clamped = min(max(manualOverride, -5.0), 35.0)
            let warning = clamped < 15.0
                ? "低温保护线（< 15°C）：潮湿环境下请注意观察机身表面"
                : nil
            return (clamped, computedDew, warning)
        }

        if let dew = computedDew {
            let floor = max(dew + cfg.safetyMarginC, cfg.minimumFloorC)
            let warning = floor < 15.0
                ? "低温保护线（< 15°C）：潮湿环境下请注意观察机身表面"
                : nil
            return (floor, dew, warning)
        }

        // No-hygrometer fallback defaults to 21.0°C when minimumFloorC is at default 20.0°C,
        // while honoring explicit user adjustments to minimumFloorC.
        let floor = (abs(cfg.minimumFloorC - minimumAutoFloorC) < 0.001)
            ? conservativeFallbackFloorC
            : cfg.minimumFloorC
        let warning = floor < 15.0
            ? "低温保护线（< 15°C）：潮湿环境下请注意观察机身表面"
            : nil
        return (floor, nil, warning)
    }

    public mutating func resetLockout() {
        lockoutActive = false
        recoveryStartedAt = nil
    }

    /// Evaluates current cold-plate temperature and firmware alert status against the safety floor.
    public mutating func evaluate(
        plateTempC: Double?,
        currentStageIndex: Int,
        subcoolingAlertActive: Bool,
        preset: HumidityPreset,
        config: DewPointConfig = .default,
        manualFloorOverrideC: Double? = nil,
        now: Date
    ) -> DewPointEvaluation {
        let cfg = config.validated()
        let floorResult = Self.effectiveFloor(
            preset: preset,
            config: cfg,
            manualFloorOverrideC: manualFloorOverrideC
        )
        let floorC = floorResult.floorC
        let marginC: Double? = plateTempC.map { $0 - floorC }

        // Hardware subcooling alert or plate <= floor triggers immediate Trip & Lockout.
        if subcoolingAlertActive || (plateTempC.map { $0 <= floorC } ?? false) {
            lockoutActive = true
            recoveryStartedAt = nil
            return DewPointEvaluation(
                zone: .trip,
                dewPointC: floorResult.dewPointC,
                effectiveFloorC: floorC,
                marginC: marginC,
                floorWarning: floorResult.warning,
                blockStepUp: true,
                forceDropOneStep: true,
                forceOffAtMinimum: currentStageIndex <= 1,
                lockoutRemainingSeconds: cfg.lockoutRecoverySeconds
            )
        }

        // If recovering from a prior Trip, require plate >= floor + 3.0°C continuously for lockoutRecoverySeconds.
        if lockoutActive {
            if let plate = plateTempC, plate >= floorC + Self.recoveryMarginAboveFloorC {
                if let started = recoveryStartedAt {
                    let elapsed = now.timeIntervalSince(started)
                    if elapsed >= cfg.lockoutRecoverySeconds {
                        lockoutActive = false
                        recoveryStartedAt = nil
                        return DewPointEvaluation(
                            zone: .normal,
                            dewPointC: floorResult.dewPointC,
                            effectiveFloorC: floorC,
                            marginC: marginC,
                            floorWarning: floorResult.warning,
                            blockStepUp: false,
                            forceDropOneStep: false,
                            forceOffAtMinimum: false,
                            lockoutRemainingSeconds: 0
                        )
                    } else {
                        return DewPointEvaluation(
                            zone: .cooldownLockout,
                            dewPointC: floorResult.dewPointC,
                            effectiveFloorC: floorC,
                            marginC: marginC,
                            floorWarning: floorResult.warning,
                            blockStepUp: true,
                            forceDropOneStep: false,
                            forceOffAtMinimum: false,
                            lockoutRemainingSeconds: max(0, cfg.lockoutRecoverySeconds - elapsed)
                        )
                    }
                } else {
                    recoveryStartedAt = now
                    return DewPointEvaluation(
                        zone: .cooldownLockout,
                        dewPointC: floorResult.dewPointC,
                        effectiveFloorC: floorC,
                        marginC: marginC,
                        floorWarning: floorResult.warning,
                        blockStepUp: true,
                        forceDropOneStep: false,
                        forceOffAtMinimum: false,
                        lockoutRemainingSeconds: cfg.lockoutRecoverySeconds
                    )
                }
            } else {
                recoveryStartedAt = nil
                return DewPointEvaluation(
                    zone: .cooldownLockout,
                    dewPointC: floorResult.dewPointC,
                    effectiveFloorC: floorC,
                    marginC: marginC,
                    floorWarning: floorResult.warning,
                    blockStepUp: true,
                    forceDropOneStep: false,
                    forceOffAtMinimum: false,
                    lockoutRemainingSeconds: cfg.lockoutRecoverySeconds
                )
            }
        }

        // Caution band: floor < plate <= floor + cautionBandC -> block step-up, drop 1 step if >= S4.
        if let plate = plateTempC, plate <= floorC + cfg.cautionBandC {
            return DewPointEvaluation(
                zone: .caution,
                dewPointC: floorResult.dewPointC,
                effectiveFloorC: floorC,
                marginC: marginC,
                floorWarning: floorResult.warning,
                blockStepUp: true,
                forceDropOneStep: currentStageIndex >= 4,
                forceOffAtMinimum: false,
                lockoutRemainingSeconds: 0
            )
        }

        return DewPointEvaluation(
            zone: .normal,
            dewPointC: floorResult.dewPointC,
            effectiveFloorC: floorC,
            marginC: marginC,
            floorWarning: floorResult.warning,
            blockStepUp: false,
            forceDropOneStep: false,
            forceOffAtMinimum: false,
            lockoutRemainingSeconds: 0
        )
    }
}
