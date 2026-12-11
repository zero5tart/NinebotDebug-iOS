import XCTest
@testable import NinebotDebugCore

final class CatalogTests: XCTestCase {
    func testModelMerge() {
        XCTAssertEqual(VehicleModelCatalog.displayName("2PDA000000000"), "MzMAX 2025 / MMAX2 110P")
        XCTAssertEqual(VehicleModelCatalog.displayName("0WDA00000000000"), "MzMIX 2024")
        XCTAssertEqual(VehicleModelCatalog.displayName("2PDD00000000000"), "Mz110 2025")
        XCTAssertNil(VehicleModelCatalog.displayName("ZZZZ"))
    }

    func testCandidateFilter() {
        XCTAssertTrue(VehicleModelCatalog.isVehicleCandidate("0WDAB2422J3513"))
        XCTAssertTrue(VehicleModelCatalog.isVehicleCandidate("4LDA00000000000"))
        // iOS 广播名偶尔只有 14 位，也要能识别出 Mz3 30。
        XCTAssertEqual(VehicleModelCatalog.scanLabel("4LDA0000000000"), "Mz3 30 (4LDA)")
        XCTAssertEqual(VehicleModelCatalog.displayName("4LDA00000000000"), "Mz3 30")
        XCTAssertFalse(VehicleModelCatalog.isVehicleCandidate("NBNavi-1"))
        XCTAssertFalse(VehicleModelCatalog.isVehicleCandidate(""))
    }

    func testAutoProfile() {
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0WDAB2422J3513"), FirmwareLibrary.mzMixV2)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "4LDA00000000000"), FirmwareLibrary.mz3_30)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "2PDE00000000000"), FirmwareLibrary.mzMix25)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "2PDD00000000000"), FirmwareLibrary.mz110_25)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "1RDF00000000000"), FirmwareLibrary.mmax2_110P)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0KDK00000000000"), FirmwareLibrary.f2z110)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "36DC00000000000"), FirmwareLibrary.fz330)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0MDA00000000000"), FirmwareLibrary.cz90)
        XCTAssertNil(FirmwareLibrary.profile(forSerial: "ZZZZ00000000000"))
    }
}

final class FirmwareLibraryTests: XCTestCase {
    func testAssetsPerProfile() {
        for profile in FirmwareLibrary.profiles {
            XCTAssertNotNil(FirmwareLibrary.stockAsset(for: profile))
            XCTAssertNotNil(FirmwareLibrary.speedAsset(for: profile))
            XCTAssertNotNil(FirmwareLibrary.disEncryptedSize(for: profile))
        }
        XCTAssertNil(FirmwareLibrary.stockAsset(for: "未知"))
    }

    func testTFTProfiles() {
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mzMixV1))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mzMixV2))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.f2z110))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mz3_30))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mzMax2025))
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.f2z110Max))
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.fz330))
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.cz90))
    }

    func testVoltageVariants() {
        XCTAssertEqual(
            FirmwareLibrary.voltageAsset(for: FirmwareLibrary.mzMixV1, stock: false),
            FirmwareLibrary.disUnlockVoltageV1Asset
        )
        XCTAssertEqual(
            FirmwareLibrary.voltageAsset(for: FirmwareLibrary.mzMixV2, stock: true),
            FirmwareLibrary.disStockVoltageV2Asset
        )
        XCTAssertNil(FirmwareLibrary.voltageAsset(for: FirmwareLibrary.mz3_30, stock: true))
    }

    func testThirdPartyFlag() {
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mmax2_110P))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mzMix25))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mz110_25))
        XCTAssertFalse(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mzMixV1))
        XCTAssertFalse(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.f2z110))
        XCTAssertFalse(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.fz330))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.cz90))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mzMax2025))
    }

    func testLightingSettingsScope() {
        XCTAssertTrue(FirmwareLibrary.hasLightingSettings(FirmwareLibrary.mzMixV1))
        XCTAssertFalse(FirmwareLibrary.hasLightingSettings(FirmwareLibrary.mzMixV2))
        XCTAssertFalse(FirmwareLibrary.hasLightingSettings(FirmwareLibrary.fz330))
        // 同步上游 v2.8.1 的 MZMIX2024 灯效固件 v7。
        XCTAssertEqual(FirmwareLibrary.lightingFirmwareEncryptedSize, 392_968)
        XCTAssertEqual(FirmwareLibrary.lightingFirmwareSha256,
                       "86c6906a5bc358d158902eb5a68ec6f907bdede15a8ec4c1679dd892b9a1691f")
    }

    func testMz110ReusesMzMIX25Assets() {
        XCTAssertEqual(FirmwareLibrary.stockAsset(for: FirmwareLibrary.mz110_25),
                       FirmwareLibrary.mzMix25StockAsset)
        XCTAssertEqual(FirmwareLibrary.speedAsset(for: FirmwareLibrary.mz110_25),
                       FirmwareLibrary.mzMix25SpeedAsset)
        XCTAssertEqual(FirmwareLibrary.stockSha256(for: FirmwareLibrary.mz110_25),
                       FirmwareLibrary.mzMix25StockSha256)
        XCTAssertEqual(FirmwareLibrary.speedSha256(for: FirmwareLibrary.mz110_25),
                       FirmwareLibrary.mzMix25SpeedSha256)
        XCTAssertEqual(FirmwareLibrary.disEncryptedSize(for: FirmwareLibrary.mz110_25),
                       FirmwareLibrary.mzMix25EncryptedSize)
        // MZ110 无 TFT / 救砖 / 时间电压资产。
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mz110_25))
        XCTAssertNil(FirmwareLibrary.rescueAsset(for: FirmwareLibrary.mz110_25))
        XCTAssertNil(FirmwareLibrary.voltageAsset(for: FirmwareLibrary.mz110_25, stock: true))
    }

    func testLabels() {
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.disStockSha256, tft: false),
            "DIS 原厂 v601"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.tftStockSha256, tft: true),
            "TFT 原厂 v341"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.f2z110TftSha256, tft: true),
            "F2z 110 TFT v342"
        )
        XCTAssertNil(FirmwareLibrary.recommendedFirmwareLabel(sha256: "deadbeef", tft: false))
    }

    func testRemovedTFT() {
        XCTAssertTrue(FirmwareLibrary.isRemovedTftFirmware(
            sha256: "118da1b5c89878569c3b4229da0189fb0aa76cfa2024732cd48f87e06ab3772b"
        ))
        XCTAssertFalse(FirmwareLibrary.isRemovedTftFirmware(sha256: FirmwareLibrary.tftStockSha256))
    }
}
