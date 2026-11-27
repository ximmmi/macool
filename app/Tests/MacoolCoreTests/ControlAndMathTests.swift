import XCTest
@testable import MacoolCore

final class ControlAndMathTests: XCTestCase {

    // MARK: - 1. AppleSMC C ABI & Live Non-Root Hardware Sensor Verification

    func testSMCKeyDataStructIsExact80Bytes() {
        XCTAssertEqual(MemoryLayout<AppleSMCSensor.SMCKeyData>.stride, 80)
        XCTAssertEqual(MemoryLayout<AppleSMCSensor.SMCKeyData>.size, 80)
    }

    func testLiveNonRootAppleSMCAndIOHIDReadersOnThisMac() throws {
        let smc = AppleSMCSensor()
        try XCTSkipIf(smc == nil, "AppleSMC IOKit service unavailable in sandbox/VM")
        if let readings = smc?.read() {
            XCTAssertGreaterThan(readings.sensorCount, 0)
            XCTAssertLessThan(readings.pollDurationMs, 50.0, "Cached AppleSMC poll should be fast (<50ms)")
            let allTemps = readings.cpuPCoreTemps + readings.cpuECoreTemps + readings.gpuTemps + readings.socPeakTemps
            XCTAssertFalse(allTemps.isEmpty)
            for t in allTemps {
                XCTAssertGreaterThan(t, 10.0)
                XCTAssertLessThan(t, 115.0)
            }
        } else {
            XCTFail("AppleSMCSensor.read() returned nil")
        }

        let hid = IOHIDThermalSensor()
        XCTAssertNotNil(hid, "IOHIDThermalSensor should initialize without root")
        if let hidReadings = hid?.read() {
            XCTAssertGreaterThan(hidReadings.sensorCount, 0)
            XCTAssertFalse(hidReadings.tdieTemps.isEmpty)
            for t in hidReadings.tdieTemps {
                XCTAssertGreaterThan(t, 10.0)
                XCTAssertLessThan(t, 115.0)
            }
        } else {
            XCTFail("IOHIDThermalSensor.read() returned nil")
        }

        let monitor = ThermalMonitor(emaAlpha: 0.15)
        let snap = monitor.sample()
        XCTAssertEqual(snap.source, .appleSMC)
        XCTAssertGreaterThan(snap.socCompositeRawC, 15.0)
        XCTAssertEqual(snap.socEmaC, snap.socCompositeRawC, accuracy: 0.001)
        XCTAssertEqual(snap.activeMetricEmaC, snap.socEmaC, accuracy: 0.001)
    }

    func testThermalMetricModeSelection() {
        let composite = ThermalMetricMode.composite.selectTemperature(cpuPeakC: 80, gpuPeakC: 60, cpuECoreMeanC: 50)
        XCTAssertEqual(composite, 0.7 * 80.0 + 0.3 * 50.0, accuracy: 0.001)
        XCTAssertEqual(ThermalMetricMode.cpuPeak.selectTemperature(cpuPeakC: 80, gpuPeakC: 60, cpuECoreMeanC: 50), 80.0, accuracy: 0.001)
        XCTAssertEqual(ThermalMetricMode.gpuPeak.selectTemperature(cpuPeakC: 80, gpuPeakC: 90, cpuECoreMeanC: 50), 90.0, accuracy: 0.001)
        XCTAssertEqual(ThermalMetricMode.maxCpuGpu.selectTemperature(cpuPeakC: 80, gpuPeakC: 90, cpuECoreMeanC: 50), 90.0, accuracy: 0.001)
    }

    // MARK: - 2. Magnus-Tetens Dew Point Table & Custom DewPointConfig (-5°C...35°C)

    func testMagnusTetens42TableEntriesMatchSpecification() {
        let ambients: [Double] = [20, 22, 24, 26, 28, 30, 32]
        let rhs: [Double] = [40, 50, 60, 70, 80, 85]

        let expectedDew: [[Double]] = [
            [6.0, 9.3, 12.0, 14.4, 16.4, 17.4],
            [7.8, 11.1, 13.9, 16.3, 18.4, 19.4],
            [9.6, 12.9, 15.8, 18.2, 20.3, 21.3],
            [11.4, 14.8, 17.6, 20.1, 22.3, 23.3],
            [13.1, 16.6, 19.5, 22.0, 24.2, 25.2],
            [14.9, 18.4, 21.4, 23.9, 26.2, 27.2],
            [16.7, 20.3, 23.3, 25.8, 28.1, 29.2]
        ]
        let expectedFloor: [[Double]] = [
            [20.0, 20.0, 20.0, 20.0, 20.0, 20.4],
            [20.0, 20.0, 20.0, 20.0, 21.4, 22.4],
            [20.0, 20.0, 20.0, 21.2, 23.3, 24.3],
            [20.0, 20.0, 20.6, 23.1, 25.3, 26.3],
            [20.0, 20.0, 22.5, 25.0, 27.2, 28.2],
            [20.0, 21.4, 24.4, 26.9, 29.2, 30.2],
            [20.0, 23.3, 26.3, 28.8, 31.1, 32.2]
        ]

        for (i, t) in ambients.enumerated() {
            for (j, rh) in rhs.enumerated() {
                let dew = DewPointGuard.dewPointC(ambientC: t, relativeHumidity: rh)
                XCTAssertEqual(dew, expectedDew[i][j], accuracy: 0.1, "Mismatch at \(t)°C / \(rh)%")

                let floorInfo = DewPointGuard.effectiveFloor(preset: .custom(ambientC: t, relativeHumidity: rh))
                XCTAssertEqual(floorInfo.floorC, expectedFloor[i][j], accuracy: 0.1, "Floor mismatch at \(t)°C / \(rh)%")
            }
        }

        let conservative = DewPointGuard.effectiveFloor(preset: .conservative21)
        XCTAssertEqual(conservative.floorC, 21.0, accuracy: 0.001)
        XCTAssertNil(conservative.dewPointC)

        let sixteenNoWarning = DewPointGuard.effectiveFloor(preset: .conservative21, manualFloorOverrideC: 16.0)
        XCTAssertEqual(sixteenNoWarning.floorC, 16.0, accuracy: 0.001)
        XCTAssertNil(sixteenNoWarning.warning)

        let lowSubZero = DewPointGuard.effectiveFloor(preset: .conservative21, manualFloorOverrideC: -5.0)
        XCTAssertEqual(lowSubZero.floorC, -5.0, accuracy: 0.001)
        XCTAssertNotNil(lowSubZero.warning)

        let clampedLow = DewPointGuard.effectiveFloor(preset: .conservative21, manualFloorOverrideC: -12.0)
        XCTAssertEqual(clampedLow.floorC, -5.0, accuracy: 0.001)
        XCTAssertNotNil(clampedLow.warning)

        let clampedHigh = DewPointGuard.effectiveFloor(preset: .conservative21, manualFloorOverrideC: 42.0)
        XCTAssertEqual(clampedHigh.floorC, 35.0, accuracy: 0.001)
        XCTAssertNil(clampedHigh.warning)
    }

    func testCustomDewPointConfigMarginsAndClamping() {
        let cfg = DewPointConfig(safetyMarginC: 5.0, minimumFloorC: 17.0, cautionBandC: 3.0, lockoutRecoverySeconds: 45.0)
        let res = DewPointGuard.effectiveFloor(preset: .airConditioned, config: cfg)
        let expectedDew = DewPointGuard.dewPointC(ambientC: 25.0, relativeHumidity: 55.0)
        XCTAssertEqual(res.floorC, expectedDew + 5.0, accuracy: 0.01)
        XCTAssertNil(res.warning)

        let lowFloorRes = DewPointGuard.effectiveFloor(preset: .dry, config: DewPointConfig(safetyMarginC: 2.0, minimumFloorC: 12.0))
        XCTAssertEqual(lowFloorRes.floorC, 12.0, accuracy: 0.01)
        XCTAssertNotNil(lowFloorRes.warning)

        let extremeLow = DewPointConfig(safetyMarginC: 20.0, minimumFloorC: -15.0, cautionBandC: 15.0, lockoutRecoverySeconds: 1.0).validated()
        XCTAssertEqual(extremeLow.safetyMarginC, 8.0)
        XCTAssertEqual(extremeLow.minimumFloorC, -5.0)
        XCTAssertEqual(extremeLow.cautionBandC, 6.0)
        XCTAssertEqual(extremeLow.lockoutRecoverySeconds, 5.0)

        let extremeHigh = DewPointConfig(safetyMarginC: 0.0, minimumFloorC: 50.0, cautionBandC: 0.1, lockoutRecoverySeconds: 300.0).validated()
        XCTAssertEqual(extremeHigh.safetyMarginC, 1.0)
        XCTAssertEqual(extremeHigh.minimumFloorC, 35.0)
        XCTAssertEqual(extremeHigh.cautionBandC, 0.5)
        XCTAssertEqual(extremeHigh.lockoutRecoverySeconds, 120.0)
    }

    // MARK: - 3. DewPointGuard Inner-Loop Zones & 30s Lockout

    func testDewPointGuardCautionTripAnd30sRecoveryLockout() {
        var guardObj = DewPointGuard()
        let t0 = Date(timeIntervalSince1970: 1_000_000)

        let cautionEval = guardObj.evaluate(
            plateTempC: 22.5,
            currentStageIndex: 4,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: t0
        )
        XCTAssertEqual(cautionEval.zone, .caution)
        XCTAssertTrue(cautionEval.blockStepUp)
        XCTAssertTrue(cautionEval.forceDropOneStep)

        let tripEval = guardObj.evaluate(
            plateTempC: 20.8,
            currentStageIndex: 1,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: t0.addingTimeInterval(2)
        )
        XCTAssertEqual(tripEval.zone, .trip)
        XCTAssertTrue(tripEval.forceDropOneStep)
        XCTAssertTrue(tripEval.forceOffAtMinimum)

        let lockoutStart = guardObj.evaluate(
            plateTempC: 24.5,
            currentStageIndex: 0,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: t0.addingTimeInterval(10)
        )
        XCTAssertEqual(lockoutStart.zone, .cooldownLockout)
        XCTAssertTrue(lockoutStart.blockStepUp)

        let stillLocked = guardObj.evaluate(
            plateTempC: 24.5,
            currentStageIndex: 0,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: t0.addingTimeInterval(39)
        )
        XCTAssertEqual(stillLocked.zone, .cooldownLockout)

        let unlocked = guardObj.evaluate(
            plateTempC: 24.5,
            currentStageIndex: 0,
            subcoolingAlertActive: false,
            preset: .conservative21,
            now: t0.addingTimeInterval(40)
        )
        XCTAssertEqual(unlocked.zone, .normal)
        XCTAssertFalse(unlocked.blockStepUp)
    }

    // MARK: - 4. 8-Stage Curve Config, Gear 0 (4W), & Backward-Compatible 7-Point Codable Migration

    func testCurveConfig8StagePresetsMonotonicValidationAnd7PointMigration() throws {
        XCTAssertEqual(ThermalCurveConfig.balanced.points.count, 8)
        XCTAssertEqual(ThermalCurveConfig.balanced.stepUpThresholdC(for: .s0), 50.0)
        XCTAssertEqual(ThermalCurveConfig.balanced.point(for: .s0)?.gear, 0)
        XCTAssertEqual(ThermalCurveConfig.balanced.stepUpThresholdC(for: .s1), 56.0)

        XCTAssertEqual(ThermalCurveConfig.quiet.stepUpThresholdC(for: .s0), 56.0)
        XCTAssertFalse(ThermalCurveConfig.quiet.allowDiablo)
        XCTAssertEqual(ThermalCurveConfig.performance.stepUpThresholdC(for: .s0), 44.0)
        XCTAssertTrue(ThermalCurveConfig.performance.allowDiablo)

        // Simulate legacy 7-point saved UserDefaults config (missing .s0)
        let legacy7Point = ThermalCurveConfig(
            preset: .custom,
            points: [
                ThermalCurvePoint(stage: .s1, triggerTempC: 58, gear: 1),
                ThermalCurvePoint(stage: .s2, triggerTempC: 64, gear: 2),
                ThermalCurvePoint(stage: .s3, triggerTempC: 71, gear: 3),
                ThermalCurvePoint(stage: .s4, triggerTempC: 77, gear: 4),
                ThermalCurvePoint(stage: .s5, triggerTempC: 83, gear: 6),
                ThermalCurvePoint(stage: .s6, triggerTempC: 88, gear: 8),
                ThermalCurvePoint(stage: .turboDiablo, triggerTempC: 93, gear: 8, isDiablo: true)
            ]
        )
        let encoded = try JSONEncoder().encode(legacy7Point)
        let decoded = try JSONDecoder().decode(ThermalCurveConfig.self, from: encoded).validated()
        XCTAssertEqual(decoded.points.count, 8)
        XCTAssertEqual(decoded.points[0].stage, .s0)
        XCTAssertEqual(decoded.points[0].gear, 0)
        XCTAssertEqual(decoded.points[0].triggerTempC, 52.0, accuracy: 0.001)
        XCTAssertEqual(decoded.points[1].triggerTempC, 58.0, accuracy: 0.001)

        // Dirty values clamp cleanly (gear 0...8, monotonic >= 2°C spacing)
        let dirty = ThermalCurveConfig(
            preset: .custom,
            points: [
                ThermalCurvePoint(stage: .s0, triggerTempC: 20, gear: -3),
                ThermalCurvePoint(stage: .s1, triggerTempC: 70, gear: 0),
                ThermalCurvePoint(stage: .s2, triggerTempC: 60, gear: 2),
                ThermalCurvePoint(stage: .s3, triggerTempC: 60, gear: 3),
                ThermalCurvePoint(stage: .s4, triggerTempC: 99, gear: 4),
                ThermalCurvePoint(stage: .s5, triggerTempC: 99, gear: 6),
                ThermalCurvePoint(stage: .s6, triggerTempC: 99, gear: 12),
                ThermalCurvePoint(stage: .turboDiablo, triggerTempC: 110, gear: 8, isDiablo: true)
            ],
            hysteresisC: 1.0,
            minimumDwellSeconds: 1.0,
            stepUpDebounceSeconds: -5.0,
            stepDownDebounceSeconds: 100.0,
            soakBackSeconds: 90.0,
            emaAlpha: 0.9
        ).validated()

        XCTAssertEqual(dirty.points.count, 8)
        XCTAssertEqual(dirty.points[0].gear, 0)
        XCTAssertEqual(dirty.points[6].gear, 8)
        for i in 1..<dirty.points.count {
            XCTAssertGreaterThanOrEqual(dirty.points[i].triggerTempC - dirty.points[i - 1].triggerTempC, 2.0)
            XCTAssertGreaterThanOrEqual(dirty.points[i].triggerTempC, 35.0)
            XCTAssertLessThanOrEqual(dirty.points[i].triggerTempC, 100.0)
        }
    }

    // MARK: - 5. IdleBehavior, 0档 4W Keep-Alive, & <15°C BreezeWarmup Tripwire

    func testIdleBehaviorKeepAlive4WAtWarmIdleAndBreezeWarmupSub15CTripwire() {
        let t0 = Date(timeIntervalSince1970: 8_000_000)

        // 1. Default .keepAlive4W settles at .s0 (0档 4W, NOT 0x1018=01) when Mac is cool & plate is warm (26°C)
        let ctrl = CoolingController(initialMode: .auto)
        var out = ctrl.step(
            input: ControllerInput(socEmaC: 42.0, plateTempC: 26.0, idleBehavior: .keepAlive4W),
            now: t0
        )
        XCTAssertEqual(out.stage, .s0)
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertEqual(out.targetGear, 0)
        XCTAssertFalse(out.targetFirmwareAI, "Must NEVER send 0x1018=01 on warm plate (>15°C) because firmware AI ramps to 27W")

        // 2. Dry winter floor = 14°C; plate drops to 13°C (< 15°C) with watts = 4W -> enters .breezeWarmup (1-2W fan+RGB)
        out = ctrl.step(
            input: ControllerInput(
                socEmaC: 42.0,
                plateTempC: 13.0,
                currentWatts: 4,
                idleBehavior: .keepAlive4W,
                manualFloorOverrideC: 14.0
            ),
            now: t0.addingTimeInterval(2)
        )
        XCTAssertEqual(out.stage, .breezeWarmup)
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertTrue(out.targetFirmwareAI)
        XCTAssertNil(out.targetGear)

        // 3. Tripwire test: if watts unexpectedly spike > 5W OR plate >= 15°C while in .breezeWarmup, immediately exit!
        out = ctrl.step(
            input: ControllerInput(
                socEmaC: 42.0,
                plateTempC: 13.5,
                currentWatts: 9,
                idleBehavior: .keepAlive4W,
                manualFloorOverrideC: 14.0
            ),
            now: t0.addingTimeInterval(4)
        )
        XCTAssertFalse(out.targetFirmwareAI, "Tripwire must exit firmware AI when watts > 5W")
        XCTAssertEqual(out.stage, .s0)
        XCTAssertTrue(out.targetPowerOn, "keepAlive4W keeps fan + RGB alive in 0档 4W")

        // 4. In .strictCondensationStop with high floor (21°C) and plate = 19°C (>= 15°C): pauses via .off (0x1011=03)
        let strictCtrl = CoolingController(initialMode: .auto)
        out = strictCtrl.step(
            input: ControllerInput(
                socEmaC: 42.0,
                plateTempC: 19.0,
                currentWatts: 4,
                idleBehavior: .strictCondensationStop,
                preset: .conservative21
            ),
            now: t0
        )
        XCTAssertEqual(out.stage, .off)
        XCTAssertFalse(out.targetPowerOn)
        XCTAssertFalse(out.targetFirmwareAI)
    }

    func testFirmwareAIModeAndEmergencyStop() {
        let ctrl = CoolingController(initialMode: .firmwareAI)
        let t0 = Date(timeIntervalSince1970: 9_000_000)

        let aiOut = ctrl.step(input: ControllerInput(socEmaC: 45.0, plateTempC: 24.0), now: t0)
        XCTAssertEqual(aiOut.stage, .firmwareAI)
        XCTAssertTrue(aiOut.targetPowerOn)
        XCTAssertTrue(aiOut.targetFirmwareAI)
        XCTAssertNil(aiOut.targetGear)

        let stopOut = ctrl.emergencyStop(now: t0.addingTimeInterval(5))
        XCTAssertEqual(stopOut.stage, .off)
        XCTAssertFalse(stopOut.targetPowerOn)
        XCTAssertFalse(stopOut.targetFirmwareAI)
        XCTAssertNil(stopOut.targetGear)
    }

    // MARK: - 6. Full-Stop Soak-Back, Dwell, Hysteresis, FanLimit & UserPause

    func testAutoHysteresisDebounceAndMinimumDwell() {
        let controller = CoolingController(initialMode: .auto)
        let t0 = Date(timeIntervalSince1970: 2_000_000)

        // With .fullStop idle, below 50°C stays OFF
        var out = controller.step(input: ControllerInput(socEmaC: 48.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0)
        XCTAssertEqual(out.stage, .off)
        XCTAssertFalse(out.targetPowerOn)

        // Crosses 63°C at t+2: starts 4s debounce
        out = controller.step(input: ControllerInput(socEmaC: 64.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(2))
        XCTAssertEqual(out.stage, .off)

        // Sustained >= 63°C for 4s (t+6): engages S2 directly
        out = controller.step(input: ControllerInput(socEmaC: 64.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(6))
        XCTAssertEqual(out.stage, .s2)
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertEqual(out.targetGear, 2)

        // Jumps to 78°C at t+10, sustained by t+14: blocked by 25s dwell
        _ = controller.step(input: ControllerInput(socEmaC: 78.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(10))
        out = controller.step(input: ControllerInput(socEmaC: 78.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(16))
        XCTAssertEqual(out.stage, .s2)

        // At t+31 (25s dwell elapsed): transitions to S4
        out = controller.step(input: ControllerInput(socEmaC: 78.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(31))
        XCTAssertEqual(out.stage, .s4)
        XCTAssertEqual(out.targetGear, 4)
    }

    func testSoakBack25sCooldownVsEmergencyCondensationBypass() {
        let controller = CoolingController(initialMode: .auto)
        let t0 = Date(timeIntervalSince1970: 3_000_000)

        _ = controller.step(input: ControllerInput(socEmaC: 65.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0)
        var out = controller.step(input: ControllerInput(socEmaC: 65.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(4))
        XCTAssertEqual(out.stage, .s2)

        // Drop EMA to 40°C (< 45°C S0 down threshold). Needs 10s debounce + 25s dwell -> t0 + 29 enters 25s S0 soak-back
        _ = controller.step(input: ControllerInput(socEmaC: 40.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(18))
        out = controller.step(input: ControllerInput(socEmaC: 40.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(29))
        XCTAssertEqual(out.stage, .s0)
        XCTAssertEqual(out.targetGear, 0)
        XCTAssertTrue(out.isSoakBackCooldownActive)
        XCTAssertTrue(out.targetPowerOn)

        out = controller.step(input: ControllerInput(socEmaC: 40.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(53))
        XCTAssertEqual(out.stage, .s0)
        XCTAssertTrue(out.isSoakBackCooldownActive)

        out = controller.step(input: ControllerInput(socEmaC: 40.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(54))
        XCTAssertEqual(out.stage, .off)
        XCTAssertFalse(out.targetPowerOn)
        XCTAssertFalse(out.isSoakBackCooldownActive)

        // Condensation trip during S0 in .fullStop bypasses directly to OFF
        let tripCtrl = CoolingController(initialMode: .auto)
        _ = tripCtrl.step(input: ControllerInput(socEmaC: 52.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0)
        out = tripCtrl.step(input: ControllerInput(socEmaC: 52.0, plateTempC: 28.0, idleBehavior: .fullStop), now: t0.addingTimeInterval(4))
        XCTAssertEqual(out.stage, .s0)

        out = tripCtrl.step(input: ControllerInput(socEmaC: 52.0, plateTempC: 20.5, idleBehavior: .fullStop), now: t0.addingTimeInterval(6))
        XCTAssertEqual(out.stage, .off)
        XCTAssertFalse(out.targetPowerOn)
        XCTAssertEqual(out.dewPointEvaluation.zone, .trip)
    }

    func testFanLimitBlocksDiabloAndCapsGears() {
        let controller = CoolingController(initialMode: .auto)
        let t0 = Date(timeIntervalSince1970: 4_000_000)

        _ = controller.step(
            input: ControllerInput(socEmaC: 94.0, plateTempC: 30.0, fanLimit: 5, allowDiablo: true),
            now: t0
        )
        var out = controller.step(
            input: ControllerInput(socEmaC: 94.0, plateTempC: 30.0, fanLimit: 5, allowDiablo: true),
            now: t0.addingTimeInterval(5)
        )
        XCTAssertEqual(out.stage, .s4)
        XCTAssertFalse(out.targetDiablo)

        _ = controller.step(
            input: ControllerInput(socEmaC: 94.0, plateTempC: 30.0, fanLimit: 8, allowDiablo: true),
            now: t0.addingTimeInterval(26)
        )
        out = controller.step(
            input: ControllerInput(socEmaC: 94.0, plateTempC: 30.0, fanLimit: 8, allowDiablo: true),
            now: t0.addingTimeInterval(31)
        )
        XCTAssertEqual(out.stage, .turboDiablo)
        XCTAssertTrue(out.targetDiablo)
    }

    func testUserPausedHardwareButtonRespectedAndManualGear0And5Preserved() {
        let controller = CoolingController(initialMode: .auto)
        let t0 = Date(timeIntervalSince1970: 5_000_000)

        _ = controller.step(input: ControllerInput(socEmaC: 70.0, plateTempC: 28.0), now: t0)
        var out = controller.step(input: ControllerInput(socEmaC: 70.0, plateTempC: 28.0), now: t0.addingTimeInterval(5))
        XCTAssertTrue(out.targetPowerOn)

        controller.notifyHardwareButtonStopped()
        out = controller.step(input: ControllerInput(socEmaC: 85.0, plateTempC: 28.0), now: t0.addingTimeInterval(10))
        XCTAssertFalse(out.targetPowerOn)
        XCTAssertTrue(out.isUserPaused)

        controller.setMode(.manual(gear: 0, diablo: false, enforceCondensationGuard: true))
        out = controller.step(input: ControllerInput(socEmaC: 45.0, plateTempC: 28.0), now: t0.addingTimeInterval(12))
        XCTAssertFalse(out.isUserPaused)
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertEqual(out.targetGear, 0)

        controller.setMode(.manual(gear: 5, diablo: false, enforceCondensationGuard: true))
        out = controller.step(input: ControllerInput(socEmaC: 45.0, plateTempC: 28.0), now: t0.addingTimeInterval(14))
        XCTAssertEqual(out.targetGear, 5)
        XCTAssertFalse(out.targetDiablo)
    }

    func testAntiCondensationMasterToggleOffAllowsSubFloorCoolingWhileOnEnforcesTrip() {
        let t0 = Date(timeIntervalSince1970: 7_000_000)

        let unguardedAuto = CoolingController(initialMode: .auto)
        _ = unguardedAuto.step(
            input: ControllerInput(socEmaC: 72.0, plateTempC: 15.0, antiCondensationEnabled: false),
            now: t0
        )
        var out = unguardedAuto.step(
            input: ControllerInput(socEmaC: 72.0, plateTempC: 15.0, antiCondensationEnabled: false),
            now: t0.addingTimeInterval(5)
        )
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertEqual(out.stage, .s3)
        XCTAssertEqual(out.dewPointEvaluation.zone, .normal)
        XCTAssertEqual(out.dewPointEvaluation.effectiveFloorC, 21.0, accuracy: 0.01)
        XCTAssertEqual(out.dewPointEvaluation.marginC ?? 0, -6.0, accuracy: 0.01)

        out = unguardedAuto.step(
            input: ControllerInput(socEmaC: 72.0, plateTempC: 15.0, antiCondensationEnabled: true),
            now: t0.addingTimeInterval(7)
        )
        XCTAssertEqual(out.dewPointEvaluation.zone, .trip)
        XCTAssertEqual(out.stage, .s2)

        let manualCtrl = CoolingController(initialMode: .manual(gear: 6, diablo: false, enforceCondensationGuard: true))
        out = manualCtrl.step(
            input: ControllerInput(socEmaC: 45.0, plateTempC: 15.0, antiCondensationEnabled: false),
            now: t0
        )
        XCTAssertTrue(out.targetPowerOn)
        XCTAssertEqual(out.targetGear, 6)

        out = manualCtrl.step(
            input: ControllerInput(socEmaC: 45.0, plateTempC: 15.0),
            now: t0.addingTimeInterval(2)
        )
        XCTAssertEqual(out.dewPointEvaluation.zone, .trip)
        XCTAssertEqual(out.targetGear, 5)
    }
}
