import CoreBluetooth
import Foundation

// MARK: - GATT UUID Constants

/// Verified BLE Service & Characteristic UUIDs for RedMagic Cooler 8 Pro (PA1256 / rm_charge_clip8_pro).
/// Verified against physical hardware (`0x2A26` hardware revision `FV1B.3.6.8`, `0x2A28` firmware revision `V8.4.7`).
public enum RedMagic8ProUUID {
    // MARK: Services

    /// Advertising Service UUID (`00004a41-0000-1000-8000-00805f9b34fb`, ASCII "JA").
    public static let advertisingService = CBUUID(string: "4A41")

    /// Primary Vendor Control & Telemetry GATT Service.
    public static let controlService = CBUUID(string: "D52082AD-E805-9F97-9D4E-1C682D9C9CE6")

    /// Standard Bluetooth Device Information Service (`0000180a-...`).
    public static let deviceInfoService = CBUUID(string: "180A")

    /// Active Telink BLE OTA Service. NEVER write during normal control.
    public static let telinkOTAService = CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1912")

    /// Legacy Gen 3-5 Telink OTA Service. NEVER write during normal control.
    public static let legacyOTAService = CBUUID(string: "00010203-0405-0607-0809-0A0B0C0D1910")

    /// OTA services that must be strictly ignored by normal control logic.
    public static let ignoredOTAServices: Set<CBUUID> = [
        telinkOTAService,
        legacyOTAService,
    ]

    // MARK: Vendor Control & Telemetry Characteristics (Service D52082AD-...)

    /// Power / Hall switch (R/W, 1B): `0x02` ON, `0x03` OFF.
    public static let powerSwitch = CBUUID(string: "1011")

    /// Combined TEC + Fan cooling gear (R/W, 1B): safe range `0x28..0x50` (Gears 0-8).
    public static let coolingGear = CBUUID(string: "1012")

    /// RGB Lighting control (R/W, 4B): `[mode, R, G, B]`; `0x06 00 00 00` = OFF.
    public static let rgbLighting = CBUUID(string: "1013")

    /// Cold-plate temperature readback (R, 1B signed): `Int8(byte) - 6` °C.
    public static let coldPlateTemp = CBUUID(string: "1014")

    /// Multiplexed status, telemetry & warning stream (Notify, 2-5B): `[subType, payload...]`.
    public static let statusNotify = CBUUID(string: "1015")

    /// Legacy ASCII debug logger (unsubscribed & silent on 8 Pro).
    public static let debugLogger = CBUUID(string: "1016")

    /// Overclock / Diablo mode (`破坏神模式`, R/W, 1B): `0x00` OFF, `0x01` ON (~37W, requires `fanLimit >= 8`).
    public static let diabloMode = CBUUID(string: "1017")

    /// AI Smart Auto-Temp (`智能温控`, R/W, 1B): `0x00` OFF, `0x01` ON (autonomous onboard loop).
    public static let aiAutoTemp = CBUUID(string: "1018")

    /// Live Fan Speed RPM stream (Notify, 2B uint16 Big-Endian).
    public static let fanRPMNotify = CBUUID(string: "1019")

    /// Live Cooling Power Watts stream (Notify, 1B uint8 `0..50` W).
    public static let wattsNotify = CBUUID(string: "101A")

    /// Fan Speed RPM readback (R, 2B uint16 Big-Endian).
    public static let fanRPMRead = CBUUID(string: "101C")

    /// Live Cooling Power Watts readback (R, 1B uint8 `0..50` W).
    public static let wattsRead = CBUUID(string: "101D")

    /// Overheat & Subcooling Protection config / alert ACK (R/W, 4B): `[flags, eventId, highThresh, lowThresh]`.
    public static let tempProtection = CBUUID(string: "101F")

    // MARK: Device Information Characteristics (Service 180A)

    /// Hardware / Platform Revision String (R, UTF-8, e.g. `"FV1B.3.6.8"`).
    public static let hardwareRevision = CBUUID(string: "2A26")

    /// Firmware / Software Revision String (R, UTF-8, e.g. `"V8.4.7"`).
    public static let softwareRevision = CBUUID(string: "2A28")

    // MARK: Connection Lifecycle Lists

    /// Characteristics subscribed via CCCD (`0x2902`) on connect.
    public static let notifyCharacteristics: [CBUUID] = [
        statusNotify,
        fanRPMNotify,
        wattsNotify,
    ]

    /// Initial state read sequence executed after GATT discovery (`0x1011..0x101F` + Device Info `2A26`/`2A28`).
    public static let initialReadCharacteristics: [CBUUID] = [
        powerSwitch,
        fanRPMRead,
        wattsRead,
        tempProtection,
        diabloMode,
        aiAutoTemp,
        coolingGear,
        rgbLighting,
        softwareRevision,
        hardwareRevision,
        coldPlateTemp,
    ]
}

// MARK: - Discovery & Passive Advertising Decoder

/// Advertising snapshot decoded from Manufacturer Specific Data (`Company ID 0x08CA` / `2250`).
public struct AdvertisingSnapshot: Equatable, Sendable {
    public let mainType: UInt8
    public let subType: UInt8
    public let hallByte: UInt8?
    public let fanGearByte: UInt8?
    public let lightBytes: Data?
    public let coldPlateTempC: Int?

    /// Convenience power flag decoded from `hallByte` (`0x02` = ON, `0x03` = OFF).
    public var isPowerOn: Bool? {
        guard let hallByte else { return nil }
        if hallByte == PowerCommand.on.rawValue { return true }
        if hallByte == PowerCommand.off.rawValue { return false }
        return nil
    }

    /// Convenience safe gear decoded from `fanGearByte` (when in `0x28...0x50`).
    public var gear: CoolerGear? {
        fanGearByte.flatMap(CoolerGear.fromReadbackByte)
    }

    public init(
        mainType: UInt8,
        subType: UInt8,
        hallByte: UInt8? = nil,
        fanGearByte: UInt8? = nil,
        lightBytes: Data? = nil,
        coldPlateTempC: Int? = nil
    ) {
        self.mainType = mainType
        self.subType = subType
        self.hallByte = hallByte
        self.fanGearByte = fanGearByte
        self.lightBytes = lightBytes
        self.coldPlateTempC = coldPlateTempC
    }
}

/// Alias for passive BLE advertising telemetry snapshot used in `DiscoveredCooler`.
public typealias PassiveAdvTelemetry = AdvertisingSnapshot

// MARK: - Extensible Cooler Model Catalog & Multi-Device Models

/// Hardware colorway variants for supported RedMagic magnetic coolers (e.g. 8 Pro Carbon Black vs Frost White).
public enum CoolerColorway: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case carbonBlack = "carbonBlack"
    case frostWhite = "frostWhite"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .carbonBlack: return "暗夜黑"
        case .frostWhite: return "霜月白"
        }
    }
}

/// Metadata descriptor for supported and upcoming magnetic cooler models.
public struct CoolerModelDescriptor: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let displayName: String
    public let modelCode: String
    public let badgeLabel: String
    public let maxWatts: Int
    public let maxRPM: Int
    public let subType: UInt8
    public let acceptedSubTypes: [UInt8]
    public let isSupported: Bool
    public let comingSoonNote: String?
    public let bleNameHints: [String]

    public init(
        id: String,
        displayName: String,
        modelCode: String,
        badgeLabel: String? = nil,
        maxWatts: Int,
        maxRPM: Int,
        subType: UInt8,
        acceptedSubTypes: [UInt8]? = nil,
        isSupported: Bool,
        comingSoonNote: String? = nil,
        bleNameHints: [String]
    ) {
        self.id = id
        self.displayName = displayName
        self.modelCode = modelCode
        self.badgeLabel = badgeLabel ?? modelCode
        self.maxWatts = maxWatts
        self.maxRPM = maxRPM
        self.subType = subType
        self.acceptedSubTypes = acceptedSubTypes ?? [subType]
        self.isSupported = isSupported
        self.comingSoonNote = comingSoonNote
        self.bleNameHints = bleNameHints
    }

    /// Whether this cooler model offers selectable Carbon Black / Frost White hardware colorways.
    public var supportsColorwaySelection: Bool { self == .redMagic8Pro }

    /// Whether this cooler model supports the interactive native 3D hero stage.
    public var supportsInteractive3D: Bool { self == .redMagic8Pro }

    /// RedMagic Cooler 8 Pro (`PA1256` / `rm_charge_clip8_pro`, 37W Diablo, fully supported).
    public static let redMagic8Pro = CoolerModelDescriptor(
        id: "rm_charge_clip8_pro",
        displayName: "RedMagic Cooler 8 Pro",
        modelCode: "PA1256",
        badgeLabel: "8 Pro",
        maxWatts: 37,
        maxRPM: 6500,
        subType: 0x08,
        acceptedSubTypes: [0x08],
        isSupported: true,
        comingSoonNote: nil,
        bleNameHints: ["RM Magcooler 8pro"]
    )

    /// RedMagic Cooler 6 Pro+ (extensible catalog placeholder).
    public static let redMagic6ProPlus = CoolerModelDescriptor(
        id: "rm_charge_clip6_pro_plus",
        displayName: "RedMagic Cooler 6 Pro+",
        modelCode: "6 Pro+",
        badgeLabel: "6 Pro+",
        maxWatts: 30,
        maxRPM: 6000,
        subType: 0x06,
        acceptedSubTypes: [0x05, 0x06],
        isSupported: false,
        comingSoonNote: "架构预留 · 即将支持",
        bleNameHints: ["REDMAGIC Cooler 6 pro+"]
    )

    /// RedMagic VC Cooler 6 Pro (`PA1246`, extensible catalog placeholder).
    public static let redMagic6Pro = CoolerModelDescriptor(
        id: "rm_charge_clip6_pro",
        displayName: "RedMagic Cooler 6 Pro",
        modelCode: "PA1246",
        badgeLabel: "6 Pro",
        maxWatts: 30,
        maxRPM: 5800,
        subType: 0x06,
        acceptedSubTypes: [0x05, 0x06],
        isSupported: false,
        comingSoonNote: "架构预留 · 即将支持",
        bleNameHints: ["RM Magcooler 6pro", "红魔散热器6pro", "PA1246"]
    )

    /// RedMagic Magnetic Cooler 5 Pro (extensible catalog placeholder).
    public static let redMagic5Pro = CoolerModelDescriptor(
        id: "rm_charge_clip5",
        displayName: "RedMagic Cooler 5 Pro",
        modelCode: "5 Pro",
        badgeLabel: "5 Pro",
        maxWatts: 36,
        maxRPM: 5500,
        subType: 0x05,
        acceptedSubTypes: [0x05],
        isSupported: false,
        comingSoonNote: "架构预留 · 即将支持",
        bleNameHints: ["RM Magcooler 5pro"]
    )

    /// RedMagic Magnetic Cooler 4 Pro (extensible catalog placeholder).
    public static let redMagic4Pro = CoolerModelDescriptor(
        id: "rm_charge_clip4",
        displayName: "RedMagic Cooler 4 Pro",
        modelCode: "4 Pro",
        badgeLabel: "4 Pro",
        maxWatts: 27,
        maxRPM: 5400,
        subType: 0x04,
        acceptedSubTypes: [0x04],
        isSupported: false,
        comingSoonNote: "架构预留 · 即将支持",
        bleNameHints: ["RM Magcooler 4pro"]
    )

    /// Ordered catalog of supported and upcoming RedMagic cooler models.
    public static let catalog: [CoolerModelDescriptor] = [
        .redMagic8Pro,
        .redMagic6ProPlus,
        .redMagic6Pro,
        .redMagic5Pro,
        .redMagic4Pro,
    ]

    /// Looks up a model descriptor by its internal ID (e.g. `"rm_charge_clip8_pro"`).
    public static func model(forID id: String) -> CoolerModelDescriptor? {
        catalog.first { $0.id == id }
    }

    /// Matches a discovered BLE peripheral's name and/or Nubia Manufacturer Specific Data (`0x08CA`)
    /// to a `CoolerModelDescriptor`. Always rejects Telink OTA bootloader advertisements (`"PPlusOTA"`).
    public static func match(name: String?, manufacturerData: Data?) -> CoolerModelDescriptor? {
        if RedMagic8ProDiscovery.isOTABootloaderName(name) {
            return nil
        }

        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Parse Nubia Company ID 0x08CA (LE: CA 08) if present
        var nubiaSubType: UInt8?
        if let mfr = manufacturerData, mfr.count >= 4 {
            let base = mfr.startIndex
            if mfr[base] == RedMagic8ProDiscovery.manufacturerIDLowByte
                && mfr[base + 1] == RedMagic8ProDiscovery.manufacturerIDHighByte
            {
                let mainType = mfr[base + 2]
                guard mainType == RedMagic8ProDiscovery.mainTypeCooler else {
                    return nil
                }
                nubiaSubType = mfr[base + 3]
            }
        }

        // 1. Exact case-insensitive name match (validated against Nubia subType when manufacturer data is present)
        if let trimmedName, !trimmedName.isEmpty {
            for candidate in catalog {
                let nameMatches = candidate.bleNameHints.contains { hint in
                    trimmedName.caseInsensitiveCompare(hint) == .orderedSame
                }
                if nameMatches {
                    if let nubiaSubType {
                        if candidate.acceptedSubTypes.contains(nubiaSubType) {
                            return candidate
                        }
                    } else {
                        return candidate
                    }
                }
            }
        }

        // 2. Manufacturer data subType fallback (e.g. when local name is omitted or differs)
        if let nubiaSubType {
            switch nubiaSubType {
            case 0x08: return .redMagic8Pro
            case 0x06: return .redMagic6Pro
            case 0x05: return .redMagic5Pro
            case 0x04: return .redMagic4Pro
            default: return nil
            }
        }

        return nil
    }
}

/// A nearby RedMagic cooler discovered during BLE scanning (`AddCoolerSheet`).
public struct DiscoveredCooler: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let bleName: String
    public let rssi: Int
    public let model: CoolerModelDescriptor
    public let passiveSnapshot: PassiveAdvTelemetry?
    public let lastSeen: Date

    public init(
        id: UUID,
        bleName: String,
        rssi: Int,
        model: CoolerModelDescriptor,
        passiveSnapshot: PassiveAdvTelemetry? = nil,
        lastSeen: Date = Date()
    ) {
        self.id = id
        self.bleName = bleName
        self.rssi = rssi
        self.model = model
        self.passiveSnapshot = passiveSnapshot
        self.lastSeen = lastSeen
    }
}

/// Persistent user-managed cooler record for the "我的散热器" sidebar device list.
public struct SavedCoolerDevice: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var customName: String
    public var bleName: String
    public var modelId: String
    public var firmwareVersion: String?
    public var hardwareVersion: String?
    public var lastConnectedAt: Date?
    public var colorway: CoolerColorway

    private enum CodingKeys: String, CodingKey {
        case id
        case customName
        case bleName
        case modelId
        case firmwareVersion
        case hardwareVersion
        case lastConnectedAt
        case colorway
    }

    /// Resolves the model descriptor from `CoolerModelDescriptor.catalog`.
    public var model: CoolerModelDescriptor {
        CoolerModelDescriptor.model(forID: modelId) ?? .redMagic8Pro
    }

    public init(
        id: UUID,
        customName: String,
        bleName: String,
        modelId: String = CoolerModelDescriptor.redMagic8Pro.id,
        firmwareVersion: String? = nil,
        hardwareVersion: String? = nil,
        lastConnectedAt: Date? = nil,
        colorway: CoolerColorway = .carbonBlack
    ) {
        self.id = id
        self.customName = customName
        self.bleName = bleName
        self.modelId = modelId
        self.firmwareVersion = firmwareVersion
        self.hardwareVersion = hardwareVersion
        self.lastConnectedAt = lastConnectedAt
        self.colorway = colorway
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.customName = try container.decode(String.self, forKey: .customName)
        self.bleName = try container.decode(String.self, forKey: .bleName)
        self.modelId = try container.decode(String.self, forKey: .modelId)
        self.firmwareVersion = try container.decodeIfPresent(String.self, forKey: .firmwareVersion)
        self.hardwareVersion = try container.decodeIfPresent(String.self, forKey: .hardwareVersion)
        self.lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        self.colorway = try container.decodeIfPresent(CoolerColorway.self, forKey: .colorway) ?? .carbonBlack
    }
}

/// Device discovery constants and matching rules for RedMagic Cooler 8 Pro.
public enum RedMagic8ProDiscovery {
    /// Expected trimmed, case-insensitive BLE advertising name.
    public static let expectedDeviceName = "RM Magcooler 8pro"

    /// Telink OTA bootloader advertising name — must be ignored for normal control.
    public static let otaDeviceName = "PPlusOTA"

    /// Vendor BLE Manufacturer Company ID (`0x08CA` / `2250`; little-endian wire bytes `[0xCA, 0x08]`).
    public static let manufacturerIDLowByte: UInt8 = 0xCA
    public static let manufacturerIDHighByte: UInt8 = 0x08

    /// Cooler device family (`mainType == 5`) and 8 Pro generation (`subType == 8`).
    public static let mainTypeCooler: UInt8 = 0x05
    public static let subType8Pro: UInt8 = 0x08

    /// Returns `true` if the advertising name indicates the Telink OTA bootloader (`"PPlusOTA"`).
    public static func isOTABootloaderName(_ name: String?) -> Bool {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return false
        }
        return trimmed.caseInsensitiveCompare(otaDeviceName) == .orderedSame
    }

    /// Returns `true` if the trimmed name matches `"RM Magcooler 8pro"` case-insensitively.
    public static func matchesDeviceName(_ name: String?) -> Bool {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return false
        }
        return trimmed.caseInsensitiveCompare(expectedDeviceName) == .orderedSame
    }

    /// Returns `true` if CoreBluetooth `CBAdvertisementDataManufacturerDataKey` starts with
    /// Company ID `0x08CA` (LE `CA 08`) followed by `mainType = 0x05, subType = 0x08`.
    public static func matchesManufacturerData(_ data: Data?) -> Bool {
        guard let data, data.count >= 4 else { return false }
        let base = data.startIndex
        return data[base] == manufacturerIDLowByte
            && data[base + 1] == manufacturerIDHighByte
            && data[base + 2] == mainTypeCooler
            && data[base + 3] == subType8Pro
    }

    /// Returns `true` if manufacturer data carries Nubia's `0x08CA` prefix with a DIFFERENT generation `(mainType, subType)`.
    public static func isDifferentNubiaDevice(_ data: Data?) -> Bool {
        guard let data, data.count >= 4 else { return false }
        let base = data.startIndex
        guard data[base] == manufacturerIDLowByte && data[base + 1] == manufacturerIDHighByte else {
            return false
        }
        return !(data[base + 2] == mainTypeCooler && data[base + 3] == subType8Pro)
    }

    /// Primary discovery filter combining name and Manufacturer Specific Data while explicitly excluding `"PPlusOTA"`.
    public static func matches8Pro(name: String?, manufacturerData: Data?) -> Bool {
        if isOTABootloaderName(name) {
            return false
        }
        if matchesManufacturerData(manufacturerData) {
            return true
        }
        if isDifferentNubiaDevice(manufacturerData) {
            return false
        }
        return matchesDeviceName(name)
    }

    /// Decodes passive telemetry embedded in CoreBluetooth Manufacturer Specific Data (`[CA, 08, main, sub, hall, fan, light(4B), temp]`).
    public static func decodeAdvertisingSnapshot(manufacturerData: Data) -> AdvertisingSnapshot? {
        guard manufacturerData.count >= 4 else { return nil }
        let base = manufacturerData.startIndex
        guard manufacturerData[base] == manufacturerIDLowByte,
              manufacturerData[base + 1] == manufacturerIDHighByte else {
            return nil
        }

        let mainType = manufacturerData[base + 2]
        let subType = manufacturerData[base + 3]
        let hallByte: UInt8? = manufacturerData.count > 4 ? manufacturerData[base + 4] : nil
        let fanGearByte: UInt8? = manufacturerData.count > 5 ? manufacturerData[base + 5] : nil
        let lightBytes: Data? = manufacturerData.count >= 10
            ? Data(manufacturerData[(base + 6)..<(base + 10)])
            : nil
        let tempC: Int?
        if manufacturerData.count > 10 {
            let rawTemp = manufacturerData[base + 10]
            if mainType == mainTypeCooler && subType == subType8Pro {
                tempC = RedMagic8ProProtocol.decodeColdPlateTemp(rawTemp)
            } else {
                tempC = Int(Int8(bitPattern: rawTemp))
            }
        } else {
            tempC = nil
        }

        return AdvertisingSnapshot(
            mainType: mainType,
            subType: subType,
            hallByte: hallByte,
            fanGearByte: fanGearByte,
            lightBytes: lightBytes,
            coldPlateTempC: tempC
        )
    }
}

// MARK: - Power, Gears, RGB & Protection Value Types

/// `0x1011` Power switch command byte.
public enum PowerCommand: UInt8, Equatable, Hashable, Codable, Sendable {
    /// Cooling ON.
    case on = 0x02
    /// Cooling OFF (stops TEC + Fan; ~1W BLE idle).
    case off = 0x03
}

/// Safe manual cooling gears (0..8) for RedMagic Cooler 8 Pro (`0x1012`).
///
/// Maps strictly to `0x28..0x50` (`40..80`), verified live on physical hardware (`V8.4.7` / `FV1B.3.6.8`):
/// - `gear0` (`0x28` = 40): verified safe ultra-low **4 W / ~3,390 RPM** (zero overdrive!).
/// - `gear1..gear8` (`0x2E..0x50`): verified discrete plateaus **9 W → 32 W** (~3,550–5,460 RPM).
/// - Values strictly `< 0x28` (e.g. `0x00..0x20`) remain blocked against the ~32 W firmware overdrive hazard.
public enum CoolerGear: Int, CaseIterable, Comparable, Codable, Hashable, Sendable, Identifiable {
    case gear0 = 0
    case gear1 = 1
    case gear2 = 2
    case gear3 = 3
    case gear4 = 4
    case gear5 = 5
    case gear6 = 6
    case gear7 = 7
    case gear8 = 8

    public var id: Int { rawValue }

    public static func < (lhs: CoolerGear, rhs: CoolerGear) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Wire byte written to `0x1012` (gears 0..8).
    public var wireByte: UInt8 {
        switch self {
        case .gear0: return 0x28 // 40
        case .gear1: return 0x2E // 46
        case .gear2: return 0x34 // 52
        case .gear3: return 0x3A // 58
        case .gear4: return 0x40 // 64
        case .gear5: return 0x44 // 68
        case .gear6: return 0x48 // 72
        case .gear7: return 0x4C // 76
        case .gear8: return 0x50 // 80
        }
    }

    /// Measured nominal power draw in Watts on `V8.4.7` / `FV1B.3.6.8`.
    public var nominalWatts: Int {
        switch self {
        case .gear0: return 4
        case .gear1: return 9
        case .gear2: return 16
        case .gear3: return 23
        case .gear4: return 26
        case .gear5: return 26
        case .gear6: return 29
        case .gear7: return 31
        case .gear8: return 32
        }
    }

    /// Measured nominal fan RPM on `V8.4.7` / `FV1B.3.6.8`.
    public var nominalRPM: Int {
        switch self {
        case .gear0: return 3390
        case .gear1: return 3550
        case .gear2: return 4050
        case .gear3: return 4200
        case .gear4: return 4550
        case .gear5: return 4950
        case .gear6: return 4980
        case .gear7: return 5180
        case .gear8: return 5460
        }
    }

    /// Human-readable Chinese label for UI sliders/badges.
    public var displayLabel: String {
        "\(rawValue)档 · ~\(nominalWatts)W"
    }

    /// Initializes a safe gear from an integer `0...8`.
    public static func clamped(gearNumber: Int) -> CoolerGear {
        let clamped = min(max(gearNumber, 0), 8)
        return CoolerGear(rawValue: clamped) ?? .gear0
    }

    /// Caps this gear by the hardware PD `fanLimit` reported in `0x1015[0x07]` (`0...min(8, max(0, fanLimit))`).
    public func capped(byFanLimit fanLimit: Int) -> CoolerGear {
        let effectiveMax = min(max(fanLimit, 0), 8)
        return CoolerGear.clamped(gearNumber: min(rawValue, effectiveMax))
    }

    /// Decodes a `0x1012` / `0x1015[0x02]` readback byte across the 9 gear brackets.
    /// Returns `nil` for bytes `< 40` (`0x28`, unsafe overdrive zone).
    public static func fromReadbackByte(_ byte: UInt8) -> CoolerGear? {
        let value = Int(byte)
        switch value {
        case 40..<43: return .gear0
        case 43..<49: return .gear1
        case 49..<55: return .gear2
        case 55..<61: return .gear3
        case 61..<67: return .gear4
        case 67..<71: return .gear5
        case 71..<74: return .gear6
        case 74..<78: return .gear7
        case 78...: return .gear8
        default: return nil
        }
    }
}

/// `0x1013` 4-byte RGB Lighting mode (`[mode, R, G, B]`).
public enum CoolerRGBMode: Equatable, Hashable, Codable, Sendable {
    /// `06 00 00 00` — Lighting OFF (hardware verified).
    case off
    /// `01 00 00 00` — Colorful / Rainbow (`炫彩`).
    case rainbow
    /// `02 00 00 00` — Colorful Breathing (`炫彩呼吸`).
    case colorBreath
    /// `03 RR GG BB` — Monochrome Breathing (`单色呼吸`).
    case monoBreath(r: UInt8, g: UInt8, b: UInt8)
    /// `04 RR GG BB` — Solid / Always-On (`常亮`).
    case solid(r: UInt8, g: UInt8, b: UInt8)

    /// Encodes to exact 4-byte wire payload for `0x1013`.
    public var encodedData: Data {
        switch self {
        case .off:
            return Data([0x06, 0x00, 0x00, 0x00])
        case .rainbow:
            return Data([0x01, 0x00, 0x00, 0x00])
        case .colorBreath:
            return Data([0x02, 0x00, 0x00, 0x00])
        case let .monoBreath(r, g, b):
            return Data([0x03, r, g, b])
        case let .solid(r, g, b):
            return Data([0x04, r, g, b])
        }
    }

    /// Decodes a 4-byte `0x1013` / `0x1015[0x03]` RGB payload.
    public static func decode(_ data: Data) -> CoolerRGBMode? {
        guard data.count >= 4 else { return nil }
        let base = data.startIndex
        let mode = data[base]
        let r = data[base + 1]
        let g = data[base + 2]
        let b = data[base + 3]

        switch mode {
        case 0x01: return .rainbow
        case 0x02: return .colorBreath
        case 0x03: return .monoBreath(r: r, g: g, b: b)
        case 0x04: return .solid(r: r, g: g, b: b)
        case 0x06: return .off
        default: return nil
        }
    }
}

/// Hardware temperature protection alert type (`0x1015` subtype `0x0A`, byte `1`).
public enum TemperatureWarningType: UInt8, Equatable, Hashable, Codable, Sendable {
    /// Overheat protection (`过热保护`).
    case overheat = 0x01
    /// Subcooling / anti-condensation protection (`过冷保护`, flashes blue LED & auto-stops after 2 min).
    case subcooling = 0x02

    public var displayTitle: String {
        switch self {
        case .overheat: return "硬件过热保护告警"
        case .subcooling: return "硬件过冷/防结露保护告警"
        }
    }
}

/// Active hardware temperature warning parsed from `0x1015` subtype `0x0A`.
public struct TemperatureWarningAlert: Equatable, Hashable, Codable, Sendable {
    public let type: TemperatureWarningType
    public let eventId: UInt8
    public let rawTemperatureByte: UInt8
    public let receivedAt: Date

    /// Signed integer interpretation of `rawTemperatureByte`.
    public var reportedTempSignedC: Int {
        Int(Int8(bitPattern: rawTemperatureByte))
    }

    public init(
        type: TemperatureWarningType,
        eventId: UInt8,
        rawTemperatureByte: UInt8,
        receivedAt: Date = Date()
    ) {
        self.type = type
        self.eventId = eventId
        self.rawTemperatureByte = rawTemperatureByte
        self.receivedAt = receivedAt
    }
}

/// `0x101F` Overheat & Subcooling Protection configuration (`[flags, eventId, highThresh, lowThresh]`).
public struct ProtectionConfig: Equatable, Hashable, Codable, Sendable {
    public static let defaultThresholdSentinel: UInt8 = 0xFF

    /// Bit 0 (`0x01`): Global protection master switch.
    public var masterSwitch: Bool
    /// Bit 1 (`0x02`): Overheat protection enable.
    public var highTempWarningEnable: Bool
    /// Bit 2 (`0x04`): Subcooling (anti-condensation) protection enable.
    public var lowTempWarningEnable: Bool
    /// Bit 3 (`0x08`): Alert acknowledgement bit.
    public var ackFlag: Bool
    /// Byte 1: Event ID (`0x00` for normal config writes; echoed alert `eventId` on ACK).
    public var eventId: UInt8
    /// Byte 2: Overheat threshold °C (`0xFF` = firmware default).
    public var highTempThreshold: UInt8
    /// Byte 3: Subcooling threshold °C (signed int8 when non-`0xFF`, e.g., `236` = `-20°C`; `0xFF` = firmware default).
    public var lowTempThreshold: UInt8

    public init(
        masterSwitch: Bool,
        highTempWarningEnable: Bool,
        lowTempWarningEnable: Bool,
        ackFlag: Bool = false,
        eventId: UInt8 = 0x00,
        highTempThreshold: UInt8 = ProtectionConfig.defaultThresholdSentinel,
        lowTempThreshold: UInt8 = ProtectionConfig.defaultThresholdSentinel
    ) {
        self.masterSwitch = masterSwitch
        self.highTempWarningEnable = highTempWarningEnable
        self.lowTempWarningEnable = lowTempWarningEnable
        self.ackFlag = ackFlag
        self.eventId = eventId
        self.highTempThreshold = highTempThreshold
        self.lowTempThreshold = lowTempThreshold
    }

    /// Factory default observed on hardware (`07 00 FF FF`).
    public static let defaultEnabled = ProtectionConfig(
        masterSwitch: true,
        highTempWarningEnable: true,
        lowTempWarningEnable: true,
        ackFlag: false,
        eventId: 0x00,
        highTempThreshold: 0xFF,
        lowTempThreshold: 0xFF
    )

    /// Overheat protection ON, subcooling 2-min shutdown OFF (`03 00 FF FF`).
    public static let subcoolingDisabled = ProtectionConfig(
        masterSwitch: true,
        highTempWarningEnable: true,
        lowTempWarningEnable: false,
        ackFlag: false,
        eventId: 0x00,
        highTempThreshold: 0xFF,
        lowTempThreshold: 0xFF
    )

    /// Reconstructed `byte[0]` bitmask.
    public var flagsByte: UInt8 {
        var flags: UInt8 = 0
        if masterSwitch { flags |= 0x01 }
        if highTempWarningEnable { flags |= 0x02 }
        if lowTempWarningEnable { flags |= 0x04 }
        if ackFlag { flags |= 0x08 }
        return flags
    }

    /// Encodes to 4-byte `0x101F` payload `[flags, eventId, highTempThreshold, lowTempThreshold]`.
    public var encodedData: Data {
        Data([flagsByte, eventId, highTempThreshold, lowTempThreshold])
    }

    /// Decodes a 4-byte `0x101F` readback.
    public static func decode(_ data: Data) -> ProtectionConfig? {
        guard data.count >= 4 else { return nil }
        let base = data.startIndex
        let flags = data[base]
        return ProtectionConfig(
            masterSwitch: (flags & 0x01) != 0,
            highTempWarningEnable: (flags & 0x02) != 0,
            lowTempWarningEnable: (flags & 0x04) != 0,
            ackFlag: (flags & 0x08) != 0,
            eventId: data[base + 1],
            highTempThreshold: data[base + 2],
            lowTempThreshold: data[base + 3]
        )
    }
}

/// Decoded state from `0x1015` subtype `0x05` (`onOutputHasLoad`).
public enum OutputLoadState: Equatable, Hashable, Sendable {
    case normalRunning            // 0x00
    case normalRunningWithNotice  // 0x01
    case hardwareStopped          // 0x7F (127)
    case wirelessLoadActive       // 0x80 (-128)
    case wirelessLoadWithNotice   // 0x81 (-127)
    case unknown(UInt8)

    public init(rawByte: UInt8) {
        switch rawByte {
        case 0x00: self = .normalRunning
        case 0x01: self = .normalRunningWithNotice
        case 0x7F: self = .hardwareStopped
        case 0x80: self = .wirelessLoadActive
        case 0x81: self = .wirelessLoadWithNotice
        default: self = .unknown(rawByte)
        }
    }

    public var isStopped: Bool {
        self == .hardwareStopped
    }

    /// `true` when bit 7 is set (`0x80` / `0x81`), indicating firmware AI Auto-Temp (`0x1018=0x01`) is active
    /// (verified live on `V8.4.7`: writing `0x1018=0x01` immediately flips `0x1015[0x05]` to `0x80`).
    public var isFirmwareAIActive: Bool {
        self == .wirelessLoadActive || self == .wirelessLoadWithNotice
    }
}

/// Multiplexed notification frame parsed from `0x1015`.
public enum StatusFrame: Equatable, Sendable {
    /// `0x01`: Power / Hall state echo.
    case powerState(rawByte: UInt8)
    /// `0x02`: Cooling gear echo.
    case coolingGear(rawByte: UInt8, gear: CoolerGear?)
    /// `0x03`: RGB lighting state echo (4 bytes `[mode, R, G, B]` if present).
    case rgbLighting(rawData: Data, mode: CoolerRGBMode?)
    /// `0x04`: Cold-plate temperature (`Int8(raw) - 6` °C).
    case coldPlateTemp(celsius: Int, rawByte: UInt8)
    /// `0x05`: Output load / running vs hardware-stopped state (`0x7F` = stopped).
    case outputLoad(state: OutputLoadState, rawByte: UInt8)
    /// `0x07`: Maximum selectable gear index allowed by USB-PD charger (`0..8`; `< 8` disables Diablo).
    case fanLimit(maxGear: Int)
    /// `0x08`: Live Fan RPM (`uint16` Big-Endian).
    case fanRPM(Int)
    /// `0x09`: Live Cooling Power in Watts (`0..50` W).
    case watts(Int)
    /// `0x0A`: Hardware temperature protection warning (`type`, `eventId`, `rawTempByte`).
    case temperatureWarning(type: TemperatureWarningType, eventId: UInt8, rawTempByte: UInt8)
    /// Any unrecognized subtype.
    case unknown(subType: UInt8, payload: Data)
}

// MARK: - Protocol Encoders & Decoders

/// Pure protocol encoders, decoders, and safety guards for RedMagic Cooler 8 Pro.
public enum RedMagic8ProProtocol {
    /// Minimum safe manual gear wire byte (`0x28` = 40, Gear 0, verified live on `V8.4.7` at ~4 W / 3,390 RPM).
    /// Values strictly `< 0x28` (e.g. `0x00..0x20`) fall into the firmware ~32 W overdrive hazard and are strictly clamped.
    public static let minSafeGearByte: UInt8 = 0x28

    /// Explicit safety floor boundary (`0x28` = 40): any byte strictly below this threshold triggers ~32 W overdrive on `V8.4.7` (hardware `FV1B.3.6.8`).
    public static let unsafeOverdriveFloorByte: UInt8 = 0x28

    /// Maximum manual gear wire byte (`0x50` = 80, Gear 8, ~31-32 W).
    public static let maxSafeGearByte: UInt8 = 0x50

    /// Gear 0 wire byte (`0x28` = 40), kept for backward compatibility with `DiagnosticsView`'s live Gear 0 bench probe.
    public static let unsafeBenchProbeGear0Byte: UInt8 = 0x28

    /// Minimum `fanLimit` required to enable 37W Diablo mode (`>= 45W` PD charger).
    public static let minDiabloFanLimit: Int = 8

    /// Cold-plate calibration offset (`Int8(raw) - 6` °C), specific to 8 Pro wire format.
    public static let coldPlateTempOffsetC: Int = -6

    /// Maximum valid power reading in the 8 Pro telemetry protocol (`0..50` W).
    public static let maxValidWatts: Int = 50

    // MARK: Safety Clamping & Encoders

    /// Clamps any manual gear wire byte strictly into `0x28...0x50`, blocking the `< 0x28` (`0x00..0x20`) ~32W overdrive hazard.
    public static func clampSafeGearByte(_ byte: UInt8) -> UInt8 {
        min(max(byte, minSafeGearByte), maxSafeGearByte)
    }

    /// Encodes `0x1011` power command (`0x02` ON / `0x03` OFF).
    public static func encodePower(_ command: PowerCommand) -> Data {
        Data([command.rawValue])
    }

    /// Encodes `0x1012` manual gear byte (guaranteed within `0x28...0x50`).
    public static func encodeGear(_ gear: CoolerGear) -> Data {
        Data([clampSafeGearByte(gear.wireByte)])
    }

    /// Encodes an arbitrary `0x1012` byte safely clamped to `0x28...0x50`.
    public static func encodeSafeGearByte(_ byte: UInt8) -> Data {
        Data([clampSafeGearByte(byte)])
    }

    /// Encodes `0x1017` Overclock / Diablo mode (`0x01` ON / `0x00` OFF).
    public static func encodeDiablo(enabled: Bool) -> Data {
        Data([enabled ? 0x01 : 0x00])
    }

    /// Encodes `0x1018` AI Smart Auto-Temp (`0x01` ON / `0x00` OFF).
    public static func encodeAIAutoTemp(enabled: Bool) -> Data {
        Data([enabled ? 0x01 : 0x00])
    }

    /// Encodes `0x1013` 4-byte RGB payload.
    public static func encodeRGB(_ mode: CoolerRGBMode) -> Data {
        mode.encodedData
    }

    /// Default `0x101F` protection config (`07 00 FF FF`: master=1, highTemp=1, lowTemp=1, FW defaults).
    public static let defaultProtectionPayload = ProtectionConfig.defaultEnabled.encodedData

    /// `0x101F` payload disabling subcooling 2-min shutdown while keeping overheat protection ON (`03 00 FF FF`).
    public static let disableSubcoolingPayload = ProtectionConfig.subcoolingDisabled.encodedData

    /// Encodes a `0x101F` alert ACK preserving existing enable bits (`flags & 0x07`) and setting `bit 3 (0x08)`.
    public static func encodeProtectionAlertAck(existingFlags: UInt8, eventId: UInt8) -> Data {
        let ackFlags = (existingFlags & 0x07) | 0x08
        return Data([ackFlags, eventId, ProtectionConfig.defaultThresholdSentinel, ProtectionConfig.defaultThresholdSentinel])
    }

    // MARK: Decoders

    /// Decodes a single cold-plate temperature byte from `0x1014` or `0x1015[0x04]`: `Int8(bitPattern: byte) - 6` °C.
    public static func decodeColdPlateTemp(_ rawByte: UInt8) -> Int {
        Int(Int8(bitPattern: rawByte)) + coldPlateTempOffsetC
    }

    /// Decodes `0x1014` 1-byte cold-plate temperature data.
    public static func decodeColdPlateTemp(_ data: Data) -> Int? {
        guard let first = data.first else { return nil }
        return decodeColdPlateTemp(first)
    }

    /// Decodes 2-byte Big-Endian Fan Speed RPM from `0x1019`, `0x101C`, or `0x1015[0x08]`.
    public static func decodeFanRPM(_ data: Data) -> Int? {
        guard data.count >= 2 else { return nil }
        let base = data.startIndex
        return (Int(data[base]) << 8) | Int(data[base + 1])
    }

    /// Decodes 1-byte live cooling power in Watts from `0x101A`, `0x101D`, or `0x1015[0x09]`.
    /// Discards values outside `0...50` W.
    public static func decodeWatts(_ data: Data) -> Int? {
        guard let first = data.first else { return nil }
        let watts = Int(first)
        guard (0...maxValidWatts).contains(watts) else { return nil }
        return watts
    }

    /// Decodes a `0x101F` 4-byte protection configuration payload.
    public static func decodeProtectionConfig(_ data: Data) -> ProtectionConfig? {
        ProtectionConfig.decode(data)
    }

    /// Decodes a multiplexed `0x1015` notification frame (`[subType, payload...]`), zero-padding short payloads to 3 bytes.
    public static func decodeStatusFrame(_ data: Data) -> StatusFrame? {
        guard !data.isEmpty else { return nil }
        let base = data.startIndex
        let subType = data[base]
        let rawPayload = data.count > 1 ? Data(data[(base + 1)..<data.endIndex]) : Data()

        // Zero-padded 3-byte payload view for short status frames
        let d0: UInt8 = rawPayload.count > 0 ? rawPayload[rawPayload.startIndex] : 0
        let d1: UInt8 = rawPayload.count > 1 ? rawPayload[rawPayload.startIndex + 1] : 0
        let d2: UInt8 = rawPayload.count > 2 ? rawPayload[rawPayload.startIndex + 2] : 0

        switch subType {
        case 0x01:
            return .powerState(rawByte: d0)

        case 0x02:
            return .coolingGear(rawByte: d0, gear: CoolerGear.fromReadbackByte(d0))

        case 0x03:
            return .rgbLighting(rawData: rawPayload, mode: CoolerRGBMode.decode(rawPayload))

        case 0x04:
            return .coldPlateTemp(celsius: decodeColdPlateTemp(d0), rawByte: d0)

        case 0x05:
            return .outputLoad(state: OutputLoadState(rawByte: d0), rawByte: d0)

        case 0x07:
            return .fanLimit(maxGear: Int(d0))

        case 0x08:
            let rpm = (Int(d0) << 8) | Int(d1)
            return .fanRPM(rpm)

        case 0x09:
            let watts = Int(d0)
            guard (0...maxValidWatts).contains(watts) else {
                return .unknown(subType: subType, payload: rawPayload)
            }
            return .watts(watts)

        case 0x0A:
            guard let warnType = TemperatureWarningType(rawValue: d0) else {
                return .unknown(subType: subType, payload: rawPayload)
            }
            return .temperatureWarning(type: warnType, eventId: d1, rawTempByte: d2)

        default:
            return .unknown(subType: subType, payload: rawPayload)
        }
    }

    /// Formats binary data as uppercase space-separated hex bytes (e.g. `"07 00 FF FF"`).
    public static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
