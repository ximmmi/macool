import Combine
import CoreBluetooth
import Foundation
import XCTest
@testable import MacoolCore

final class CorePerfTests: XCTestCase {
    // MARK: - SavedCoolerDevice Hardware Version Backward-Compatible Codable

    func testSavedCoolerDeviceHardwareVersionBackwardCompatibleCodable() throws {
        let deviceID = UUID()
        let legacyJSON = """
        {
            "id": "\(deviceID.uuidString)",
            "customName": "旧版记录",
            "bleName": "RM Magcooler 8pro",
            "modelId": "rm_charge_clip8_pro",
            "firmwareVersion": "V8.4.7"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(SavedCoolerDevice.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.firmwareVersion, "V8.4.7")
        XCTAssertNil(decodedLegacy.hardwareVersion)
        XCTAssertEqual(decodedLegacy.colorway, .carbonBlack)

        let full = SavedCoolerDevice(
            id: deviceID,
            customName: "桌面散热器 8 Pro",
            bleName: "RM Magcooler 8pro",
            modelId: CoolerModelDescriptor.redMagic8Pro.id,
            firmwareVersion: "V8.4.7",
            hardwareVersion: "FV1B.3.6.8",
            lastConnectedAt: Date(timeIntervalSince1970: 1_795_400_999),
            colorway: .frostWhite
        )
        let encoded = try JSONEncoder().encode(full)
        let roundTripped = try JSONDecoder().decode(SavedCoolerDevice.self, from: encoded)
        XCTAssertEqual(roundTripped, full)
        XCTAssertEqual(roundTripped.firmwareVersion, "V8.4.7")
        XCTAssertEqual(roundTripped.hardwareVersion, "FV1B.3.6.8")
    }

    // MARK: - Telemetry Diffing, 1s Numeric Coalescing & Cold-Plate Callback

    @MainActor
    func testTelemetryDiffingCoalescingAndColdPlateCallback() {
        let manager = CoolerBLEManager(startCentralManager: false)
        var objectWillChangeCount = 0
        let cancellable = manager.objectWillChange.sink { _ in
            objectWillChangeCount += 1
        }
        defer { cancellable.cancel() }

        var coldPlateEvents: [Double] = []
        manager.onColdPlateTempChanged = { temp in
            coldPlateEvents.append(temp)
        }

        let t0 = Date(timeIntervalSince1970: 10_000)

        // 1. Heartbeat / no-op status frames (powerState, coolingGear, unknown) must emit ZERO objectWillChange
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x01, 0x02, 0x00, 0x00]), now: t0)
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x02, 0x40, 0x00, 0x00]), now: t0.addingTimeInterval(0.1))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0xFF, 0x01, 0x02, 0x03]), now: t0.addingTimeInterval(0.2))
        XCTAssertEqual(objectWillChangeCount, 0)
        XCTAssertTrue(coldPlateEvents.isEmpty)

        // 2. First continuous numeric update publishes immediately (leading edge) & fires onColdPlateTempChanged
        // Raw 0x1E = 30 -> 30 - 6 = 24°C
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.statusNotify,
            data: Data([0x04, 0x1E, 0x00, 0x00]),
            now: t0.addingTimeInterval(1.0)
        )
        XCTAssertEqual(manager.telemetry.coldPlateC, 24)
        XCTAssertEqual(objectWillChangeCount, 1)
        XCTAssertEqual(coldPlateEvents, [24.0])

        // 3. Repeated identical cold-plate temp emits ZERO objectWillChange & ZERO callbacks
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.statusNotify,
            data: Data([0x04, 0x1E, 0x00, 0x00]),
            now: t0.addingTimeInterval(1.2)
        )
        XCTAssertEqual(objectWillChangeCount, 1)
        XCTAssertEqual(coldPlateEvents, [24.0])

        // 4. Rapid numeric changes within the 1.0s coalesce window do NOT immediately fire objectWillChange
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.fanRPMNotify,
            data: Data([0x0F, 0x1E]), // 3870 RPM
            now: t0.addingTimeInterval(1.25)
        )
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.wattsNotify,
            data: Data([0x10]), // 16W
            now: t0.addingTimeInterval(1.50)
        )
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.statusNotify,
            data: Data([0x04, 0x1D, 0x00, 0x00]), // 29 - 6 = 23°C
            now: t0.addingTimeInterval(1.75)
        )
        XCTAssertEqual(objectWillChangeCount, 1, "Numeric updates inside 1.0s coalesce window should not churn @Published telemetry")
        XCTAssertEqual(manager.telemetry.coldPlateC, 24)
        XCTAssertNil(manager.telemetry.fanRPM)
        XCTAssertNil(manager.telemetry.watts)

        // 5. Once >= 1.0s elapses, next flush/update publishes ALL coalesced numeric changes in a single emission
        manager._testFlushPendingTelemetry(now: t0.addingTimeInterval(2.05))
        XCTAssertEqual(objectWillChangeCount, 2)
        XCTAssertEqual(manager.telemetry.coldPlateC, 23)
        XCTAssertEqual(manager.telemetry.fanRPM, 3870)
        XCTAssertEqual(manager.telemetry.watts, 16)
        XCTAssertEqual(coldPlateEvents, [24.0, 23.0])

        // 6. Discrete changes (version, fanLimit, hardwareStopped, firmwareAI, alert) publish IMMEDIATELY even inside coalesce window
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.wattsNotify,
            data: Data([0x17]), // 23W (queued in numeric coalesce window)
            now: t0.addingTimeInterval(2.20)
        )
        XCTAssertEqual(objectWillChangeCount, 2)

        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.statusNotify,
            data: Data([0x07, 0x06, 0x00, 0x00]), // discrete fanLimit = 6
            now: t0.addingTimeInterval(2.30)
        )
        XCTAssertEqual(objectWillChangeCount, 3, "Discrete fanLimit change must publish immediately")
        XCTAssertEqual(manager.telemetry.fanLimit, 6)
        XCTAssertEqual(manager.telemetry.watts, 23)

        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.hardwareRevision,
            data: Data("FV1B.3.6.8".utf8),
            now: t0.addingTimeInterval(2.35)
        )
        manager._testIngestCharacteristicValue(
            uuid: RedMagic8ProUUID.softwareRevision,
            data: Data("V8.4.7".utf8),
            now: t0.addingTimeInterval(2.40)
        )
        XCTAssertEqual(manager.telemetry.hardwareVersion, "FV1B.3.6.8")
        XCTAssertEqual(manager.telemetry.firmwareVersion, "V8.4.7")
        XCTAssertEqual(objectWillChangeCount, 5)
    }

    // MARK: - Decoupled Event Log Ring Buffer & Lazy Hex Formatting

    @MainActor
    func testDecoupledEventLogZeroChurnWhenClosedAndLazySyncSnapshot() {
        let manager = CoolerBLEManager(startCentralManager: false)
        var eventLogEmissions = 0
        let cancellable = manager.$eventLog.dropFirst().sink { _ in
            eventLogEmissions += 1
        }
        defer { cancellable.cancel() }

        let t0 = Date(timeIntervalSince1970: 20_000)

        // Default: diagnostics capture disabled -> ingest 250 status frames
        for i in 0..<250 {
            let payload = Data([0x01, UInt8(i & 0xFF), 0x00, 0x00])
            manager._testIngestCharacteristicValue(
                uuid: RedMagic8ProUUID.statusNotify,
                data: payload,
                now: t0.addingTimeInterval(Double(i) * 0.25)
            )
        }

        // @Published eventLog must remain untouched (zero churn while Diagnostics tab is closed)
        XCTAssertTrue(manager.eventLog.isEmpty)
        XCTAssertEqual(eventLogEmissions, 0)
        XCTAssertEqual(manager._testBufferedEventLogCount, 200, "Internal ring buffer must stay capped at 200 entries")

        // Exported diagnostics snapshot still includes formatted hex entries even before syncEventLogSnapshot()
        let report = manager.formattedDiagnosticsSnapshot()
        XCTAssertTrue(report.contains("Recent BLE Events (last 40)"))
        XCTAssertTrue(report.contains("01 F9 00 00")) // 249 = 0xF9

        // syncEventLogSnapshot materializes lazy hex payloads in a single @Published emission
        manager.syncEventLogSnapshot()
        XCTAssertEqual(manager.eventLog.count, 200)
        XCTAssertEqual(eventLogEmissions, 1)
        XCTAssertEqual(manager.eventLog.last?.hexPayload, "01 F9 00 00")

        // Repeated syncEventLogSnapshot with no new logs emits ZERO additional updates
        manager.syncEventLogSnapshot()
        XCTAssertEqual(eventLogEmissions, 1)

        // Enabling diagnostics capture syncs immediately, and clearEventLog clears both buffers
        manager.setDiagnosticsCaptureEnabled(true)
        manager.clearEventLog()
        XCTAssertTrue(manager.eventLog.isEmpty)
        XCTAssertEqual(manager._testBufferedEventLogCount, 0)
        manager.setDiagnosticsCaptureEnabled(false)
    }

    // MARK: - Bounded Scan Backoff Schedule & Reset

    @MainActor
    func testBoundedScanBackoffScheduleAndReset() {
        XCTAssertEqual(CoolerBLEManager.scanBackoffSchedule, [10.0, 30.0, 60.0, 120.0])
        XCTAssertEqual(CoolerBLEManager.scanWindowDurationSeconds, 7.0)
        XCTAssertEqual(CoolerBLEManager.discoveryAutoStopSeconds, 30.0)

        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 0), 10.0)
        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 1), 30.0)
        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 2), 60.0)
        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 3), 120.0)
        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 4), 120.0)
        XCTAssertEqual(CoolerBLEManager.scanBackoffDelay(forAttempt: 99), 120.0)

        let manager = CoolerBLEManager(startCentralManager: false)
        XCTAssertEqual(manager._testScanBackoffIndex, 0)
        XCTAssertEqual(manager._testAdvanceScanBackoffForTesting(), 10.0)
        XCTAssertEqual(manager._testAdvanceScanBackoffForTesting(), 30.0)
        XCTAssertEqual(manager._testAdvanceScanBackoffForTesting(), 60.0)
        XCTAssertEqual(manager._testAdvanceScanBackoffForTesting(), 120.0)
        XCTAssertEqual(manager._testScanBackoffIndex, 4)

        manager.resetReconnectBackoffAndRetryIfNeeded()
        XCTAssertEqual(manager._testScanBackoffIndex, 0)
        XCTAssertEqual(manager._testAdvanceScanBackoffForTesting(), 10.0)
    }

    // MARK: - AppleSMC Diagnostics Key Gating, Lazy IOHID & Thread Safety

    func testAppleSMCDiagnosticsKeyClassification() {
        let diagKeys = ["Ts0P", "Ts1P", "TB0T", "TB1T", "TB2T", "PSTR"]
        for key in diagKeys {
            XCTAssertTrue(AppleSMCSensor._testIsDiagnosticsOnlyKey(key), "\(key) must be gated as diagnostics-only")
        }

        let coreKeys = ["Tp01", "Te05", "Tg0f", "TCMz", "TCMb", "TVh0", "TVm1"]
        for key in coreKeys {
            XCTAssertFalse(AppleSMCSensor._testIsDiagnosticsOnlyKey(key), "\(key) must remain active during routine cooling")
        }
    }

    func testTelemetryDiffClassificationIgnoresHeartbeatTimestampOnly() {
        let base = CoolerTelemetry(coldPlateC: 22, fanRPM: 3600, watts: 12, fanLimit: 8, lastUpdated: Date(timeIntervalSince1970: 100))

        var heartbeatOnly = base
        heartbeatOnly.lastUpdated = Date(timeIntervalSince1970: 200)
        XCTAssertEqual(heartbeatOnly.diff(from: base), .none)

        var numericChanged = base
        numericChanged.fanRPM = 3650
        XCTAssertEqual(numericChanged.diff(from: base), .numericOnly)

        var discreteChanged = base
        discreteChanged.isHardwareStopped = true
        XCTAssertEqual(discreteChanged.diff(from: base), .discrete)

        var versionChanged = base
        versionChanged.hardwareVersion = "FV1B.3.6.8"
        XCTAssertEqual(versionChanged.diff(from: base), .discrete)
    }

    func testBLEQueueBridgeStateKeepsCacheFreshAcrossDiagnosticsAndGear0Probe() {
        let bridge = BLEQueueBridgeState()

        // 1. Diagnostics toggle: 20°C -> open diagnostics -> drop to 15°C -> close diagnostics -> warm back to 20°C MUST forward!
        let temp20 = Data([0x04, 0x1A, 0x00, 0x00]) // 26 - 6 = 20°C
        let temp15 = Data([0x04, 0x15, 0x00, 0x00]) // 21 - 6 = 15°C
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil))
        XCTAssertFalse(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil))

        bridge.setDiagnosticsCaptureEnabled(true)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil), "Diagnostics capture must forward unchanged frames")
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp15, errorDesc: nil))

        bridge.setDiagnosticsCaptureEnabled(false)
        XCTAssertFalse(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp15, errorDesc: nil), "Repeated 15°C after closing diagnostics should be deduplicated")
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil), "Returning to 20°C after closing diagnostics MUST NOT be dropped as stale")
        XCTAssertFalse(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil))

        // 2. Gear 0 probe: 9W -> probe active -> 32W -> probe ends -> 9W MUST forward!
        let watts9 = Data([0x09])
        let watts32 = Data([0x20])
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts9, errorDesc: nil))
        XCTAssertFalse(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts9, errorDesc: nil))

        bridge.setRunningGear0Probe(true)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts32, errorDesc: nil))

        bridge.setRunningGear0Probe(false)
        XCTAssertFalse(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts32, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts9, errorDesc: nil), "Returning to 9W after Gear 0 probe MUST NOT be dropped as stale")

        // 3. outputLoad across diagnostics: normalRunning -> diagnostics ON -> hardwareStopped -> diagnostics OFF -> normalRunning MUST forward!
        let runFrame = Data([0x05, 0x00, 0x00, 0x00])
        let stopFrame = Data([0x05, 0x7F, 0x00, 0x00])
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: runFrame, errorDesc: nil))
        bridge.setDiagnosticsCaptureEnabled(true)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: stopFrame, errorDesc: nil))
        bridge.setDiagnosticsCaptureEnabled(false)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: runFrame, errorDesc: nil), "Resuming normalRunning after stop during diagnostics MUST forward")

        // 4. Readback characteristics (0x1014, 0x101C, 0x101D, 0x1013) always forward and update cache
        bridge.setInFlightReadUUID(RedMagic8ProUUID.coldPlateTemp)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.coldPlateTemp, data: Data([0x15]), errorDesc: nil)) // 15°C
        bridge.setInFlightReadUUID(nil)
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: temp20, errorDesc: nil), "Notify 20°C after 15°C readback MUST forward")

        let rpm4000 = Data([0x0F, 0xA0])
        let rpm3500 = Data([0x0D, 0xAC])
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.fanRPMNotify, data: rpm4000, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.fanRPMRead, data: rpm3500, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.fanRPMNotify, data: rpm4000, errorDesc: nil), "Notify 4000 RPM after 3500 RPM readback MUST forward")

        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsRead, data: watts32, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.wattsNotify, data: watts9, errorDesc: nil), "Notify 9W after 32W readback MUST forward")

        let rgbOff = CoolerRGBMode.off.encodedData
        let rgbRainbow = CoolerRGBMode.rainbow.encodedData
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x03]) + rgbOff, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.rgbLighting, data: rgbRainbow, errorDesc: nil))
        XCTAssertTrue(bridge.shouldForwardValueUpdate(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x03]) + rgbOff, errorDesc: nil), "Notify RGB off after rainbow readback MUST forward")
    }

    func testThermalMonitorLazyIOHIDDiagnosticsKeyGatingAndConcurrency() throws {
        let monitor = ThermalMonitor(emaAlpha: 0.15)
        let normalSnap = monitor.sample()

        if normalSnap.source == .appleSMC {
            // IOHIDThermalSensor must NOT be initialized eagerly when AppleSMC is available
            XCTAssertFalse(
                monitor._testHasInitializedHIDSensor,
                "IOHIDThermalSensor should remain lazily uninitialized when AppleSMC succeeds"
            )

            // Routine sample() (includeDiagnosticsKeys == false) must skip diagnostics-only keys
            XCTAssertNil(normalSnap.chassisC)
            XCTAssertNil(normalSnap.batteryC)
            XCTAssertNil(normalSnap.systemPowerW)
            XCTAssertGreaterThan(normalSnap.cpuPeakC, 10.0)
            XCTAssertLessThan(normalSnap.cpuPeakC, 115.0)

            // Diagnostics sample(includeDiagnosticsKeys: true) reads diagnostics keys when present on hardware
            let diagSnap = monitor.sample(includeDiagnosticsKeys: true)
            XCTAssertEqual(diagSnap.source, .appleSMC)
            if let smc = AppleSMCSensor(), smc._testDiagnosticsKeyCount > 0 {
                let normalReadings = try XCTUnwrap(smc.read(includeDiagnosticsKeys: false))
                let diagReadings = try XCTUnwrap(smc.read(includeDiagnosticsKeys: true))
                XCTAssertTrue(normalReadings.chassisTemps.isEmpty)
                XCTAssertTrue(normalReadings.batteryTemps.isEmpty)
                XCTAssertNil(normalReadings.systemPowerW)
                XCTAssertGreaterThanOrEqual(diagReadings.sensorCount, normalReadings.sensorCount)
                let hasAnyDiagValue = !diagReadings.chassisTemps.isEmpty
                    || !diagReadings.batteryTemps.isEmpty
                    || diagReadings.systemPowerW != nil
                XCTAssertTrue(hasAnyDiagValue, "Expected at least one diagnostics SMC key value when includeDiagnosticsKeys == true")
            }
        }

        // Thread-safety stress test across concurrent background utility queues
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "io.github.ximmmi.macool.test.thermal", qos: .utility, attributes: .concurrent)
        let resultsLock = NSLock()
        var snapshots: [ThermalSnapshot] = []

        for idx in 0..<16 {
            group.enter()
            queue.async {
                let snap = monitor.sample(includeDiagnosticsKeys: idx % 2 == 0)
                resultsLock.lock()
                snapshots.append(snap)
                resultsLock.unlock()
                group.leave()
            }
        }

        XCTAssertEqual(group.wait(timeout: .now() + 10.0), .success)
        XCTAssertEqual(snapshots.count, 16)
        for snap in snapshots {
            XCTAssertTrue(snap.cpuPeakC.isFinite && snap.cpuPeakC > 10.0 && snap.cpuPeakC < 115.0)
            XCTAssertTrue(snap.activeMetricEmaC.isFinite && snap.activeMetricEmaC > 10.0 && snap.activeMetricEmaC < 115.0)
        }
    }
}
