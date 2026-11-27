import Foundation
import XCTest
@testable import MacoolCore

final class ColorwayTests: XCTestCase {
    func testCoolerColorwayRawValuesDisplayNamesAndCodableRoundTrip() throws {
        XCTAssertEqual(CoolerColorway.allCases, [.carbonBlack, .frostWhite])
        XCTAssertEqual(CoolerColorway.carbonBlack.rawValue, "carbonBlack")
        XCTAssertEqual(CoolerColorway.frostWhite.rawValue, "frostWhite")
        XCTAssertEqual(CoolerColorway.carbonBlack.id, "carbonBlack")
        XCTAssertEqual(CoolerColorway.frostWhite.id, "frostWhite")
        XCTAssertEqual(CoolerColorway.carbonBlack.displayName, "暗夜黑")
        XCTAssertEqual(CoolerColorway.frostWhite.displayName, "霜月白")

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for colorway in CoolerColorway.allCases {
            let encoded = try encoder.encode(colorway)
            let decoded = try decoder.decode(CoolerColorway.self, from: encoded)
            XCTAssertEqual(decoded, colorway)
        }
    }

    func testSavedCoolerDeviceLegacyJSONWithoutColorwayDefaultsToCarbonBlack() throws {
        let deviceID = UUID()
        let legacyJSON = """
        {
            "id": "\(deviceID.uuidString)",
            "customName": "桌面散热器 8 Pro",
            "bleName": "RM Magcooler 8pro",
            "modelId": "rm_charge_clip8_pro",
            "firmwareVersion": "V8.4.7"
        }
        """

        let decoded = try JSONDecoder().decode(SavedCoolerDevice.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, deviceID)
        XCTAssertEqual(decoded.customName, "桌面散热器 8 Pro")
        XCTAssertEqual(decoded.bleName, "RM Magcooler 8pro")
        XCTAssertEqual(decoded.modelId, CoolerModelDescriptor.redMagic8Pro.id)
        XCTAssertEqual(decoded.firmwareVersion, "V8.4.7")
        XCTAssertNil(decoded.lastConnectedAt)
        XCTAssertEqual(decoded.colorway, .carbonBlack)
    }

    func testSavedCoolerDeviceColorwayDefaultAndCodableRoundTrip() throws {
        let defaultDevice = SavedCoolerDevice(
            id: UUID(),
            customName: "默认黑",
            bleName: "RM Magcooler 8pro"
        )
        XCTAssertEqual(defaultDevice.colorway, .carbonBlack)

        let whiteDevice = SavedCoolerDevice(
            id: UUID(),
            customName: "霜月白 8 Pro",
            bleName: "RM Magcooler 8pro",
            modelId: CoolerModelDescriptor.redMagic8Pro.id,
            firmwareVersion: "V8.4.7",
            lastConnectedAt: Date(timeIntervalSince1970: 1_795_400_123),
            colorway: .frostWhite
        )

        let data = try JSONEncoder().encode(whiteDevice)
        let decoded = try JSONDecoder().decode(SavedCoolerDevice.self, from: data)
        XCTAssertEqual(decoded, whiteDevice)
        XCTAssertEqual(decoded.colorway, .frostWhite)
        XCTAssertEqual(decoded.model.badgeLabel, "8 Pro")
    }

    func testCoolerModelDescriptorColorwayAnd3DCapabilities() {
        // RedMagic Cooler 8 Pro supports colorway switching and interactive 3D
        let model8Pro = CoolerModelDescriptor.redMagic8Pro
        XCTAssertTrue(model8Pro.supportsColorwaySelection)
        XCTAssertTrue(model8Pro.supportsInteractive3D)
        XCTAssertEqual(model8Pro.badgeLabel, "8 Pro")

        // All other catalog models disable colorway selection and interactive 3D
        let otherModels = CoolerModelDescriptor.catalog.filter { $0 != .redMagic8Pro }
        XCTAssertFalse(otherModels.isEmpty)
        for model in otherModels {
            XCTAssertFalse(model.supportsColorwaySelection, "\(model.id) should not support colorway selection")
            XCTAssertFalse(model.supportsInteractive3D, "\(model.id) should not support interactive 3D")
            XCTAssertFalse(model.badgeLabel.isEmpty, "\(model.id) should provide a non-empty badge label")
        }
    }
}
