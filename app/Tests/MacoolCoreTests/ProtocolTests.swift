import CoreBluetooth
import Foundation
import XCTest
@testable import MacoolCore

final class ProtocolTests: XCTestCase {
    // MARK: - UUID & OTA Safety Constants

    func testUUIDConstantsMatchWireSpec() {
        XCTAssertEqual(RedMagic8ProUUID.advertisingService, CBUUID(string: "00004A41-0000-1000-8000-00805F9B34FB"))
        XCTAssertEqual(RedMagic8ProUUID.controlService, CBUUID(string: "D52082AD-E805-9F97-9D4E-1C682D9C9CE6"))
        XCTAssertEqual(RedMagic8ProUUID.deviceInfoService, CBUUID(string: "180A"))

        XCTAssertEqual(RedMagic8ProUUID.powerSwitch, CBUUID(string: "1011"))
        XCTAssertEqual(RedMagic8ProUUID.coolingGear, CBUUID(string: "1012"))
        XCTAssertEqual(RedMagic8ProUUID.rgbLighting, CBUUID(string: "1013"))
        XCTAssertEqual(RedMagic8ProUUID.coldPlateTemp, CBUUID(string: "1014"))
        XCTAssertEqual(RedMagic8ProUUID.statusNotify, CBUUID(string: "1015"))
        XCTAssertEqual(RedMagic8ProUUID.diabloMode, CBUUID(string: "1017"))
        XCTAssertEqual(RedMagic8ProUUID.aiAutoTemp, CBUUID(string: "1018"))
        XCTAssertEqual(RedMagic8ProUUID.fanRPMNotify, CBUUID(string: "1019"))
        XCTAssertEqual(RedMagic8ProUUID.wattsNotify, CBUUID(string: "101A"))
        XCTAssertEqual(RedMagic8ProUUID.fanRPMRead, CBUUID(string: "101C"))
        XCTAssertEqual(RedMagic8ProUUID.wattsRead, CBUUID(string: "101D"))
        XCTAssertEqual(RedMagic8ProUUID.tempProtection, CBUUID(string: "101F"))
        XCTAssertEqual(RedMagic8ProUUID.hardwareRevision, CBUUID(string: "2A26"))
        XCTAssertEqual(RedMagic8ProUUID.softwareRevision, CBUUID(string: "2A28"))

        // 8 Pro subscribes to 1015, 1019, 101A (and never 1016)
        XCTAssertEqual(
            RedMagic8ProUUID.notifyCharacteristics,
            [RedMagic8ProUUID.statusNotify, RedMagic8ProUUID.fanRPMNotify, RedMagic8ProUUID.wattsNotify]
        )
        XCTAssertFalse(RedMagic8ProUUID.notifyCharacteristics.contains(RedMagic8ProUUID.debugLogger))

        // Telink OTA services must be explicitly ignored
        XCTAssertTrue(RedMagic8ProUUID.ignoredOTAServices.contains(CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1912")))
        XCTAssertTrue(RedMagic8ProUUID.ignoredOTAServices.contains(CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1910")))
    }

    // MARK: - Discovery & Manufacturer Data (`0x08CA`)

    func testDiscoveryNameAndManufacturerFilter() {
        let validMfr8Pro = Data([0xCA, 0x08, 0x05, 0x08, 0x02, 0x40, 0x06, 0x00, 0x00, 0x00, 0x1E])
        let mfr6Pro = Data([0xCA, 0x08, 0x05, 0x06, 0x02, 0x40])
        let mfr5Pro = Data([0xCA, 0x08, 0x05, 0x05, 0x02, 0x40])

        // Exact & case/whitespace-insensitive name match
        XCTAssertTrue(RedMagic8ProDiscovery.matches8Pro(name: "RM Magcooler 8pro", manufacturerData: nil))
        XCTAssertTrue(RedMagic8ProDiscovery.matches8Pro(name: "  rm magcooler 8pro \n", manufacturerData: nil))

        // Manufacturer Data (0x08CA LE + mainType=5, subType=8) matches even without local name
        XCTAssertTrue(RedMagic8ProDiscovery.matches8Pro(name: nil, manufacturerData: validMfr8Pro))
        XCTAssertTrue(RedMagic8ProDiscovery.matches8Pro(name: "RM Magcooler 8pro", manufacturerData: validMfr8Pro))

        // Reject OTA bootloader name even if manufacturer bytes somehow matched
        XCTAssertTrue(RedMagic8ProDiscovery.isOTABootloaderName("PPlusOTA"))
        XCTAssertTrue(RedMagic8ProDiscovery.isOTABootloaderName(" pplusota "))
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "PPlusOTA", manufacturerData: validMfr8Pro))
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "PPlusOTA", manufacturerData: nil))

        // Reject other cooler generations
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "RM Magcooler 6pro", manufacturerData: mfr6Pro))
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "RM Magcooler 5pro", manufacturerData: mfr5Pro))
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "RM Magcooler 8pro", manufacturerData: mfr6Pro))
        XCTAssertFalse(RedMagic8ProDiscovery.matches8Pro(name: "Random Device", manufacturerData: Data([0x4C, 0x00, 0x05, 0x08])))
    }

    func testDecodeAdvertisingSnapshot() {
        // [CA 08] Company ID 2250 LE, [05 08] 8 Pro, [02] hall ON, [40] gear 4, [04 FF 00 80] solid RGB, [1E] raw temp 30 -> 24°C
        let raw = Data([0xCA, 0x08, 0x05, 0x08, 0x02, 0x40, 0x04, 0xFF, 0x00, 0x80, 0x1E])
        let snap = RedMagic8ProDiscovery.decodeAdvertisingSnapshot(manufacturerData: raw)

        XCTAssertNotNil(snap)
        XCTAssertEqual(snap?.mainType, 0x05)
        XCTAssertEqual(snap?.subType, 0x08)
        XCTAssertEqual(snap?.hallByte, 0x02)
        XCTAssertEqual(snap?.fanGearByte, 0x40)
        XCTAssertEqual(snap?.lightBytes, Data([0x04, 0xFF, 0x00, 0x80]))
        XCTAssertEqual(snap?.coldPlateTempC, 24) // 30 - 6 = 24°C

        // Wrong company ID returns nil
        XCTAssertNil(RedMagic8ProDiscovery.decodeAdvertisingSnapshot(manufacturerData: Data([0x4C, 0x00, 0x05, 0x08])))
        // Too short returns nil
        XCTAssertNil(RedMagic8ProDiscovery.decodeAdvertisingSnapshot(manufacturerData: Data([0xCA, 0x08, 0x05])))
    }

    // MARK: - Safe 9-Gear Mapping (`0x28..0x50`) & `< 0x28` Overdrive Clamp Protection

    func testSafeGearTableMatchesLiveV847Bench() {
        let expected: [(CoolerGear, UInt8, Int, Int)] = [
            (.gear0, 0x28, 4, 3390),
            (.gear1, 0x2E, 9, 3550),
            (.gear2, 0x34, 16, 4050),
            (.gear3, 0x3A, 23, 4200),
            (.gear4, 0x40, 26, 4550),
            (.gear5, 0x44, 26, 4950),
            (.gear6, 0x48, 29, 4980),
            (.gear7, 0x4C, 31, 5180),
            (.gear8, 0x50, 32, 5460),
        ]

        XCTAssertEqual(CoolerGear.allCases.count, 9)
        XCTAssertEqual(CoolerGear.gear0.displayLabel, "0档 · ~4W")
        for (gear, byte, watts, rpm) in expected {
            XCTAssertEqual(gear.wireByte, byte)
            XCTAssertEqual(gear.nominalWatts, watts)
            XCTAssertEqual(gear.nominalRPM, rpm)
            XCTAssertEqual(RedMagic8ProProtocol.encodeGear(gear), Data([byte]))
            XCTAssertEqual(CoolerGear.fromReadbackByte(byte), gear)
        }

        // Bytes strictly below 0x28 (40) remain invalid/unsafe overdrive zone
        XCTAssertEqual(RedMagic8ProProtocol.unsafeOverdriveFloorByte, 0x28)
        XCTAssertEqual(RedMagic8ProProtocol.unsafeBenchProbeGear0Byte, 0x28)
        XCTAssertNil(CoolerGear.fromReadbackByte(0x27))
        XCTAssertNil(CoolerGear.fromReadbackByte(0x00))
    }

    func testClampSafeGearByteBlocksSub0x28OverdriveHazard() {
        // Every value strictly below 0x28 (40) — e.g. 0x00..0x27 — MUST clamp to 0x28 (Gear 0, 4W)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x00), 0x28)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x20), 0x28)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x27), 0x28)
        XCTAssertEqual(RedMagic8ProProtocol.encodeSafeGearByte(0x00), Data([0x28]))

        // Valid range 0x28..0x50 passes through unchanged
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x28), 0x28)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x2E), 0x2E)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x40), 0x40)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x50), 0x50)

        // Values above 0x50 clamp to 0x50
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0x51), 0x50)
        XCTAssertEqual(RedMagic8ProProtocol.clampSafeGearByte(0xFF), 0x50)

        // Gear number clamping & PD fanLimit capping (0...8)
        XCTAssertEqual(CoolerGear.clamped(gearNumber: -2), .gear0)
        XCTAssertEqual(CoolerGear.clamped(gearNumber: 0), .gear0)
        XCTAssertEqual(CoolerGear.clamped(gearNumber: 8), .gear8)
        XCTAssertEqual(CoolerGear.clamped(gearNumber: 99), .gear8)

        XCTAssertEqual(CoolerGear.gear8.capped(byFanLimit: 5), .gear5)
        XCTAssertEqual(CoolerGear.gear3.capped(byFanLimit: 5), .gear3)
        XCTAssertEqual(CoolerGear.gear4.capped(byFanLimit: 0), .gear0)
    }

    // MARK: - Cold-Plate Temperature (`Int8 - 6` °C)

    func testColdPlateTempSignedDecodingWithMinus6Offset() {
        // Verified sub-zero and positive values for 8 Pro cold-plate wire format
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0xF5), -17) // -11 - 6 = -17°C
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0xF2), -20) // -14 - 6 = -20°C
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0x00), -6)  //   0 - 6 = -6°C
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0x06), 0)   //   6 - 6 = 0°C
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0x1E), 24)  //  30 - 6 = 24°C
        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(0x24), 30)  //  36 - 6 = 30°C

        XCTAssertEqual(RedMagic8ProProtocol.decodeColdPlateTemp(Data([0xF5])), -17)
        XCTAssertNil(RedMagic8ProProtocol.decodeColdPlateTemp(Data()))
    }

    // MARK: - Fan RPM (uint16 Big-Endian) & Power Watts (`0..50` W)

    func testFanRPMBigEndianDecoding() {
        XCTAssertEqual(RedMagic8ProProtocol.decodeFanRPM(Data([0x0F, 0x1E])), 3870)
        XCTAssertEqual(RedMagic8ProProtocol.decodeFanRPM(Data([0x17, 0x70])), 6000)
        XCTAssertEqual(RedMagic8ProProtocol.decodeFanRPM(Data([0x19, 0x96])), 6550)
        XCTAssertEqual(RedMagic8ProProtocol.decodeFanRPM(Data([0x00, 0x00])), 0)
        XCTAssertNil(RedMagic8ProProtocol.decodeFanRPM(Data([0x0F])))
        XCTAssertNil(RedMagic8ProProtocol.decodeFanRPM(Data()))

        // Non-zero startIndex Data slice safety
        let padded = Data([0xAA, 0x0F, 0x1E, 0xBB])
        let slice = padded[1..<3]
        XCTAssertEqual(RedMagic8ProProtocol.decodeFanRPM(slice), 3870)
    }

    func testWattsDecodingRangeValidation() {
        XCTAssertEqual(RedMagic8ProProtocol.decodeWatts(Data([0x00])), 0)
        XCTAssertEqual(RedMagic8ProProtocol.decodeWatts(Data([0x09])), 9)
        XCTAssertEqual(RedMagic8ProProtocol.decodeWatts(Data([0x25])), 37)
        XCTAssertEqual(RedMagic8ProProtocol.decodeWatts(Data([0x32])), 50)
        // Out of 0..50W wire range must be discarded
        XCTAssertNil(RedMagic8ProProtocol.decodeWatts(Data([0x33])))
        XCTAssertNil(RedMagic8ProProtocol.decodeWatts(Data([0xFF])))
        XCTAssertNil(RedMagic8ProProtocol.decodeWatts(Data()))
    }

    // MARK: - `0x1015` Multiplexed Status Frames

    func testStatusNotifyMuxFrames() {
        // 0x01 Power state echo
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x01, 0x02, 0x00, 0x00])),
            .powerState(rawByte: 0x02)
        )

        // 0x02 Gear echo
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x02, 0x40, 0x00, 0x00])),
            .coolingGear(rawByte: 0x40, gear: .gear4)
        )

        // 0x03 4-byte RGB echo
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x03, 0x04, 0x10, 0x80, 0xFF])),
            .rgbLighting(rawData: Data([0x04, 0x10, 0x80, 0xFF]), mode: .solid(r: 0x10, g: 0x80, b: 0xFF))
        )

        // 0x04 Cold-plate temp (0xF5 -> -17°C, 0x1E -> 24°C)
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x04, 0xF5, 0x00, 0x00])),
            .coldPlateTemp(celsius: -17, rawByte: 0xF5)
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x04, 0x1E, 0x00, 0x00])),
            .coldPlateTemp(celsius: 24, rawByte: 0x1E)
        )

        // 0x05 Output load / stopped state (05 7F 00 00 = stopped, 05 00 <stale> 00 = running)
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x05, 0x7F, 0x00, 0x00])),
            .outputLoad(state: .hardwareStopped, rawByte: 0x7F)
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x05, 0x00, 0x1E, 0x00])),
            .outputLoad(state: .normalRunning, rawByte: 0x00)
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x05, 0x80, 0x00, 0x00])),
            .outputLoad(state: .wirelessLoadActive, rawByte: 0x80)
        )

        // 0x07 PD fanLimit
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x07, 0x08, 0x1E, 0x00])),
            .fanLimit(maxGear: 8)
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x07, 0x05, 0x00, 0x00])),
            .fanLimit(maxGear: 5)
        )

        // 0x08 Fan RPM BE
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x08, 0x0F, 0x1E, 0x00])),
            .fanRPM(3870)
        )

        // 0x09 Live Power Watts
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x09, 0x25, 0x00, 0x00])),
            .watts(37)
        )

        // 0x0A Overheat & Subcooling Protection Alerts
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x0A, 0x01, 0x05, 0x3C])),
            .temperatureWarning(type: .overheat, eventId: 0x05, rawTempByte: 0x3C)
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.decodeStatusFrame(Data([0x0A, 0x02, 0x09, 0xFE])),
            .temperatureWarning(type: .subcooling, eventId: 0x09, rawTempByte: 0xFE)
        )

        // Empty data returns nil
        XCTAssertNil(RedMagic8ProProtocol.decodeStatusFrame(Data()))
    }

    // MARK: - `0x101F` Protection Config Bitmasks & Alert ACK

    func testProtectionConfigBitmasksAndAlertAck() {
        // Hardware default readback: 07 00 FF FF
        let defaultBytes = Data([0x07, 0x00, 0xFF, 0xFF])
        let decoded = RedMagic8ProProtocol.decodeProtectionConfig(defaultBytes)
        XCTAssertEqual(decoded, ProtectionConfig.defaultEnabled)
        XCTAssertEqual(decoded?.masterSwitch, true)
        XCTAssertEqual(decoded?.highTempWarningEnable, true)
        XCTAssertEqual(decoded?.lowTempWarningEnable, true)
        XCTAssertEqual(decoded?.ackFlag, false)
        XCTAssertEqual(decoded?.eventId, 0x00)
        XCTAssertEqual(decoded?.highTempThreshold, 0xFF)
        XCTAssertEqual(decoded?.lowTempThreshold, 0xFF)
        XCTAssertEqual(decoded?.encodedData, defaultBytes)
        XCTAssertEqual(RedMagic8ProProtocol.defaultProtectionPayload, defaultBytes)

        // Subcooling disabled: 03 00 FF FF
        let subOff = RedMagic8ProProtocol.decodeProtectionConfig(Data([0x03, 0x00, 0xFF, 0xFF]))
        XCTAssertEqual(subOff, ProtectionConfig.subcoolingDisabled)
        XCTAssertEqual(subOff?.lowTempWarningEnable, false)
        XCTAssertEqual(subOff?.highTempWarningEnable, true)
        XCTAssertEqual(RedMagic8ProProtocol.disableSubcoolingPayload, Data([0x03, 0x00, 0xFF, 0xFF]))

        // Alert ACK preserves bits 0..2 and sets bit 3 (0x08)
        XCTAssertEqual(
            RedMagic8ProProtocol.encodeProtectionAlertAck(existingFlags: 0x07, eventId: 0x09),
            Data([0x0F, 0x09, 0xFF, 0xFF])
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.encodeProtectionAlertAck(existingFlags: 0x03, eventId: 0x04),
            Data([0x0B, 0x04, 0xFF, 0xFF])
        )
        XCTAssertEqual(
            RedMagic8ProProtocol.encodeProtectionAlertAck(existingFlags: 0xFF, eventId: 0x01),
            Data([0x0F, 0x01, 0xFF, 0xFF])
        )

        // Too short payload rejected
        XCTAssertNil(RedMagic8ProProtocol.decodeProtectionConfig(Data([0x07, 0x00, 0xFF])))
    }

    // MARK: - `0x1013` RGB Encoders & Decoders

    func testRGBLightingEncodersAndDecoders() {
        XCTAssertEqual(CoolerRGBMode.off.encodedData, Data([0x06, 0x00, 0x00, 0x00]))
        XCTAssertEqual(CoolerRGBMode.rainbow.encodedData, Data([0x01, 0x00, 0x00, 0x00]))
        XCTAssertEqual(CoolerRGBMode.colorBreath.encodedData, Data([0x02, 0x00, 0x00, 0x00]))
        XCTAssertEqual(CoolerRGBMode.monoBreath(r: 0xFF, g: 0x00, b: 0x40).encodedData, Data([0x03, 0xFF, 0x00, 0x40]))
        XCTAssertEqual(CoolerRGBMode.solid(r: 0x00, g: 0x80, b: 0xFF).encodedData, Data([0x04, 0x00, 0x80, 0xFF]))

        // Round-trip decoding
        let allModes: [CoolerRGBMode] = [
            .off,
            .rainbow,
            .colorBreath,
            .monoBreath(r: 0x12, g: 0x34, b: 0x56),
            .solid(r: 0xAA, g: 0xBB, b: 0xCC),
        ]
        for mode in allModes {
            XCTAssertEqual(CoolerRGBMode.decode(mode.encodedData), mode)
        }

        // Legacy 0x11 and short frames return nil
        XCTAssertNil(CoolerRGBMode.decode(Data([0x11, 0x00, 0x00, 0x00])))
        XCTAssertNil(CoolerRGBMode.decode(Data([0x06, 0x00, 0x00])))
    }

    // MARK: - Power, Diablo & AI Auto Encoders

    func testModeCommandEncoders() {
        XCTAssertEqual(RedMagic8ProProtocol.encodePower(.on), Data([0x02]))
        XCTAssertEqual(RedMagic8ProProtocol.encodePower(.off), Data([0x03]))
        XCTAssertEqual(RedMagic8ProProtocol.encodeDiablo(enabled: true), Data([0x01]))
        XCTAssertEqual(RedMagic8ProProtocol.encodeDiablo(enabled: false), Data([0x00]))
        XCTAssertEqual(RedMagic8ProProtocol.encodeAIAutoTemp(enabled: true), Data([0x01]))
        XCTAssertEqual(RedMagic8ProProtocol.encodeAIAutoTemp(enabled: false), Data([0x00]))
    }

    // MARK: - CoolerBLEManager Behavioral & Safety Guarantees (Headless / No Hardware Needed)

    @MainActor
    func testBLEManagerReadbackImmunityAndHardwareButtonDetection() {
        let manager = CoolerBLEManager(startCentralManager: false)
        XCTAssertFalse(manager.readBackReflectsState)

        var unexpectedStopCount = 0
        manager.onUnexpectedHardwareStop = {
            unexpectedStopCount += 1
        }

        // Simulate initial idle connect readbacks: 0x1011=02, 0x1012=00, 0x101F=07 00 FF FF, 0x2A28="FV1B.3.6.8"
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.powerSwitch, data: Data([0x02]))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.coolingGear, data: Data([0x00]))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.tempProtection, data: Data([0x07, 0x00, 0xFF, 0xFF]))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.softwareRevision, data: Data("FV1B.3.6.8".utf8))

        XCTAssertEqual(manager.telemetry.lastRawReadbacks["1011"], Data([0x02]))
        XCTAssertEqual(manager.telemetry.lastRawReadbacks["1012"], Data([0x00]))
        XCTAssertEqual(manager.telemetry.protectionConfig, ProtectionConfig.defaultEnabled)
        XCTAssertEqual(manager.telemetry.firmwareVersion, "FV1B.3.6.8")

        // When host has NOT commanded ON, receiving 05 7F sets isHardwareStopped=true WITHOUT triggering unexpected stop
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x7F, 0x00, 0x00]))
        XCTAssertTrue(manager.telemetry.isHardwareStopped)
        XCTAssertEqual(manager.telemetry.fanRPM, 0)
        XCTAssertEqual(unexpectedStopCount, 0)

        // Now simulate host commanding ON, running at 4050 RPM, then user presses physical button (05 7F)
        manager._testSetCommandedState(powerOn: true, gear: .gear2, diablo: false)
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x00, 0x00, 0x00]))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.fanRPMNotify, data: Data([0x0F, 0xD2])) // 4050
        XCTAssertFalse(manager.telemetry.isHardwareStopped)
        XCTAssertEqual(manager.telemetry.fanRPM, 4050)

        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x7F, 0x00, 0x00]))
        XCTAssertTrue(manager.telemetry.isHardwareStopped)
        XCTAssertEqual(manager.telemetry.fanRPM, 0)
        XCTAssertEqual(unexpectedStopCount, 1)

        // Repeated 05 7F frames while already stopped must NOT fire callback repeatedly
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x7F, 0x00, 0x00]))
        XCTAssertEqual(unexpectedStopCount, 1)
    }

    @MainActor
    func testBLEManagerAlertDeduplicationAndFanLimitDiabloGate() {
        let manager = CoolerBLEManager(startCentralManager: false)
        var alerts: [TemperatureWarningAlert] = []
        manager.onProtectionAlert = { alerts.append($0) }

        // PD fanLimit < 8 blocks Diablo
        XCTAssertTrue(manager.telemetry.supportsDiabloByPD) // defaults to 8
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x07, 0x05, 0x00, 0x00]))
        XCTAssertEqual(manager.telemetry.fanLimit, 5)
        XCTAssertFalse(manager.telemetry.supportsDiabloByPD)

        // Subcooling alert eventId=7 arrives twice -> deduplicated to 1 callback
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x0A, 0x02, 0x07, 0x02]))
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x0A, 0x02, 0x07, 0x02]))
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.type, .subcooling)
        XCTAssertEqual(alerts.first?.eventId, 7)
        XCTAssertEqual(manager.telemetry.activeAlert?.eventId, 7)

        // New eventId=8 fires again
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x0A, 0x01, 0x08, 0x3C]))
        XCTAssertEqual(alerts.count, 2)
        XCTAssertEqual(alerts.last?.type, .overheat)
        XCTAssertEqual(alerts.last?.eventId, 8)
    }

    // MARK: - Extensible Multi-Device Model Catalog & Persistence

    func testCoolerModelDescriptorCatalogAndMatching() {
        // Catalog integrity: 8 Pro supported, upcoming models present & marked unsupported
        XCTAssertEqual(CoolerModelDescriptor.catalog.count, 5)
        XCTAssertEqual(CoolerModelDescriptor.redMagic8Pro.id, "rm_charge_clip8_pro")
        XCTAssertEqual(CoolerModelDescriptor.redMagic8Pro.modelCode, "PA1256")
        XCTAssertEqual(CoolerModelDescriptor.redMagic8Pro.maxWatts, 37)
        XCTAssertEqual(CoolerModelDescriptor.redMagic8Pro.maxRPM, 6500)
        XCTAssertEqual(CoolerModelDescriptor.redMagic8Pro.subType, 0x08)
        XCTAssertTrue(CoolerModelDescriptor.redMagic8Pro.isSupported)
        XCTAssertNil(CoolerModelDescriptor.redMagic8Pro.comingSoonNote)

        for upcoming in CoolerModelDescriptor.catalog where upcoming.id != CoolerModelDescriptor.redMagic8Pro.id {
            XCTAssertFalse(upcoming.isSupported)
            XCTAssertNotNil(upcoming.comingSoonNote)
        }

        let mfr8Pro = Data([0xCA, 0x08, 0x05, 0x08, 0x02, 0x40])
        let mfr6Pro = Data([0xCA, 0x08, 0x05, 0x06, 0x02, 0x40])
        let mfr5Pro = Data([0xCA, 0x08, 0x05, 0x05, 0x02, 0x40])
        let mfr4Pro = Data([0xCA, 0x08, 0x05, 0x04, 0x02, 0x40])
        let mfrNonCooler = Data([0xCA, 0x08, 0x02, 0x08]) // mainType != 5

        // 8 Pro matching
        XCTAssertEqual(CoolerModelDescriptor.match(name: "RM Magcooler 8pro", manufacturerData: nil), .redMagic8Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "  rm magcooler 8pro ", manufacturerData: mfr8Pro), .redMagic8Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: nil, manufacturerData: mfr8Pro), .redMagic8Pro)

        // Upcoming RedMagic models
        XCTAssertEqual(CoolerModelDescriptor.match(name: "REDMAGIC Cooler 6 pro+", manufacturerData: mfr6Pro), .redMagic6ProPlus)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "REDMAGIC Cooler 6 pro+", manufacturerData: mfr5Pro), .redMagic6ProPlus)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "RM Magcooler 6pro", manufacturerData: mfr6Pro), .redMagic6Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "PA1246", manufacturerData: nil), .redMagic6Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "RM Magcooler 5pro", manufacturerData: mfr5Pro), .redMagic5Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: nil, manufacturerData: mfr5Pro), .redMagic5Pro)
        XCTAssertEqual(CoolerModelDescriptor.match(name: "RM Magcooler 4pro", manufacturerData: mfr4Pro), .redMagic4Pro)

        // Conflicting mfr subType must NOT match 8 Pro
        let conflict = CoolerModelDescriptor.match(name: "RM Magcooler 8pro", manufacturerData: mfr6Pro)
        XCTAssertNotEqual(conflict, .redMagic8Pro)
        XCTAssertEqual(conflict?.isSupported, false)

        // Strict OTA bootloader & non-cooler rejection
        XCTAssertNil(CoolerModelDescriptor.match(name: "PPlusOTA", manufacturerData: mfr8Pro))
        XCTAssertNil(CoolerModelDescriptor.match(name: "pplusota", manufacturerData: nil))
        XCTAssertNil(CoolerModelDescriptor.match(name: "RM Magcooler 8pro", manufacturerData: mfrNonCooler))
        XCTAssertNil(CoolerModelDescriptor.match(name: "AirPods Pro", manufacturerData: Data([0x4C, 0x00, 0x05, 0x08])))
    }

    func testSavedCoolerDeviceCodableRoundTripAndPassiveTelemetry() throws {
        let deviceID = UUID()
        let connectedDate = Date(timeIntervalSince1970: 1_795_400_000)
        let original = SavedCoolerDevice(
            id: deviceID,
            customName: "桌面散热器 8 Pro",
            bleName: "RM Magcooler 8pro",
            modelId: CoolerModelDescriptor.redMagic8Pro.id,
            firmwareVersion: "V8.4.7",
            lastConnectedAt: connectedDate
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SavedCoolerDevice.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.model, .redMagic8Pro)
        XCTAssertEqual(decoded.model.badgeLabel, "8 Pro")

        // PassiveAdvTelemetry alias & convenience getters
        let advData = Data([0xCA, 0x08, 0x05, 0x08, 0x02, 0x40, 0x06, 0x00, 0x00, 0x00, 0x1E])
        let snap: PassiveAdvTelemetry? = RedMagic8ProDiscovery.decodeAdvertisingSnapshot(manufacturerData: advData)
        XCTAssertEqual(snap?.isPowerOn, true)
        XCTAssertEqual(snap?.gear, .gear4)
        XCTAssertEqual(snap?.coldPlateTempC, 24)
    }

    @MainActor
    func testBLEManagerDiscoveryLifecycleAndForgetPeripheral() {
        let suiteName = "io.github.ximmmi.macool.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = CoolerBLEManager(userDefaults: defaults, startCentralManager: false)
        XCTAssertFalse(manager.isDiscoveryScanning)
        XCTAssertTrue(manager.discoveredCoolers.isEmpty)
        XCTAssertNil(manager.activePeripheralID)

        manager.startDiscoveryScan()
        XCTAssertTrue(manager.isDiscoveryScanning)

        manager.stopDiscoveryScan()
        XCTAssertFalse(manager.isDiscoveryScanning)

        // Forget peripheral clears persisted lastPeripheralUUID
        let testID = UUID()
        defaults.set(testID.uuidString, forKey: "io.github.ximmmi.macool.lastPeripheralUUID")
        manager.forgetPeripheral(id: testID)
        XCTAssertNil(defaults.string(forKey: "io.github.ximmmi.macool.lastPeripheralUUID"))
    }

    @MainActor
    func testFirmwareAIStatus0x80ParsingAndCommandTransitions() {
        let manager = CoolerBLEManager(startCentralManager: false)
        XCTAssertFalse(manager.telemetry.isFirmwareAIActive)

        // 0x1015[0x05] == 0x80 / 0x81 marks firmware AI active (distinct from 0x7F stopped & 0x00 manual)
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x80, 0x00, 0x00]))
        XCTAssertTrue(manager.telemetry.isFirmwareAIActive)
        XCTAssertFalse(manager.telemetry.isHardwareStopped)

        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x81, 0x00, 0x00]))
        XCTAssertTrue(manager.telemetry.isFirmwareAIActive)
        XCTAssertFalse(manager.telemetry.isHardwareStopped)

        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x00, 0x00, 0x00]))
        XCTAssertFalse(manager.telemetry.isFirmwareAIActive)
        XCTAssertFalse(manager.telemetry.isHardwareStopped)

        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x7F, 0x00, 0x00]))
        XCTAssertFalse(manager.telemetry.isFirmwareAIActive)
        XCTAssertTrue(manager.telemetry.isHardwareStopped)

        // Clear stopped state and verify command transition planner:
        // 1. Gear 0 (0x28 = 4W) startup sequence: 1018=00 -> 1017=00 -> 1011=02 -> 1012=28
        manager._testIngestCharacteristicValue(uuid: RedMagic8ProUUID.statusNotify, data: Data([0x05, 0x00, 0x00, 0x00]))
        let toGear0 = manager.planCoolingWrites(powerOn: true, gear: .gear0, diablo: false, firmwareAI: false, force: false)
        XCTAssertEqual(toGear0?.map(\.uuid), [
            RedMagic8ProUUID.aiAutoTemp,
            RedMagic8ProUUID.diabloMode,
            RedMagic8ProUUID.powerSwitch,
            RedMagic8ProUUID.coolingGear,
        ])
        XCTAssertEqual(toGear0?.map(\.data), [Data([0x00]), Data([0x00]), Data([0x02]), Data([0x28])])

        // Identical gear0 call deduplicates cleanly
        XCTAssertNil(manager.planCoolingWrites(powerOn: true, gear: .gear0, diablo: false, firmwareAI: false, force: false))

        // 2. Transition gear0 (4W) -> firmwareAI (0x1018=01) MUST NOT deduplicate; writes 1018=01 directly
        let toAI = manager.planCoolingWrites(powerOn: true, gear: nil, diablo: false, firmwareAI: true, force: false)
        XCTAssertEqual(toAI?.map(\.uuid), [RedMagic8ProUUID.aiAutoTemp])
        XCTAssertEqual(toAI?.map(\.data), [Data([0x01])])

        // Repeated firmwareAI deduplicates
        XCTAssertNil(manager.planCoolingWrites(powerOn: true, gear: nil, diablo: false, firmwareAI: true, force: false))

        // 3. Transition firmwareAI -> gear0 (4W) MUST disable 0x1018=00 and write 0x1012=28
        let backToGear0 = manager.planCoolingWrites(powerOn: true, gear: .gear0, diablo: false, firmwareAI: false, force: false)
        XCTAssertEqual(backToGear0?.map(\.uuid), [RedMagic8ProUUID.aiAutoTemp, RedMagic8ProUUID.coolingGear])
        XCTAssertEqual(backToGear0?.map(\.data), [Data([0x00]), Data([0x28])])

        // 4. Hard OFF clears 0x1018=00, 0x1017=00, then writes 0x1011=03
        let toOff = manager.planCoolingWrites(powerOn: false, gear: nil, diablo: false, firmwareAI: false, force: false)
        XCTAssertEqual(toOff?.map(\.uuid), [
            RedMagic8ProUUID.aiAutoTemp,
            RedMagic8ProUUID.diabloMode,
            RedMagic8ProUUID.powerSwitch,
        ])
        XCTAssertEqual(toOff?.map(\.data), [Data([0x00]), Data([0x00]), Data([0x03])])
    }
}
