import XCTest
@testable import NinebotDebugCore

final class CatalogTests: XCTestCase {
    func testModelMerge() {
        XCTAssertEqual(VehicleModelCatalog.displayName("2PDA000000000"), "MzMAX 2025 / MMAX2 110P")
        XCTAssertEqual(VehicleModelCatalog.displayName("0WDA00000000000"), "MzMIX 2024")
        XCTAssertEqual(VehicleModelCatalog.displayName("2PDD00000000000"), "Mz110 2025")
        XCTAssertEqual(VehicleModelCatalog.displayName("36DB00000000000"), "Fz3 110")
        XCTAssertEqual(VehicleModelCatalog.displayName("N9DP00000000000"), "Fz110")
        XCTAssertEqual(VehicleModelCatalog.displayName("N9DF00000000000"), "F90M")
        XCTAssertNil(VehicleModelCatalog.displayName("ZZZZ"))
    }

    func testF90mMasking() {
        XCTAssertTrue(VehicleModelCatalog.isF90mSerial("N9DF00000001234"))
        XCTAssertFalse(VehicleModelCatalog.isF90mSerial("N9DP00000001234"))
        XCTAssertEqual(VehicleModelCatalog.visibleDeviceName("N9DF00000001234"), "****1234")
        XCTAssertEqual(VehicleModelCatalog.visibleDeviceName("0WDAB2422J3513"), "0WDAB2422J3513")
        // F90M 不展示四位代号。
        XCTAssertEqual(VehicleModelCatalog.scanLabel("N9DF00000001234"), "F90M")
        XCTAssertEqual(VehicleModelCatalog.scanLabel("4LDA00000000000"), "Mz3 30 (4LDA)")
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
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0WDAB2422J3513"), FirmwareLibrary.mzMixV1)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "4LDA00000000000"), FirmwareLibrary.mz3_30)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "2PDE00000000000"), FirmwareLibrary.mzMix25)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "2PDD00000000000"), FirmwareLibrary.mz110_25)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "1RDF00000000000"), FirmwareLibrary.mmax2_110P)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0KDK00000000000"), FirmwareLibrary.f2z110Max)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "36DC00000000000"), FirmwareLibrary.fz330)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "36DB00000000000"), FirmwareLibrary.fz3_110)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "0MDA00000000000"), FirmwareLibrary.cz90)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "2VDA00000000000"), FirmwareLibrary.mmax110Mk2)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "N9DP00000000000"), FirmwareLibrary.f90m)
        XCTAssertEqual(FirmwareLibrary.profile(forSerial: "N9DF00000000000"), FirmwareLibrary.f90m)
        XCTAssertNil(FirmwareLibrary.profile(forSerial: "ZZZZ00000000000"))
    }
}

final class FirmwareLibraryTests: XCTestCase {
    func testAssetsPerProfile() {
        for profile in FirmwareLibrary.profiles {
            XCTAssertNotNil(FirmwareLibrary.stockAsset(for: profile))
            XCTAssertNotNil(FirmwareLibrary.stockSha256(for: profile))
            XCTAssertNotNil(FirmwareLibrary.disEncryptedSize(for: profile))
            if FirmwareLibrary.hasSpeedFirmware(profile) {
                XCTAssertNotNil(FirmwareLibrary.speedAsset(for: profile))
                XCTAssertNotNil(FirmwareLibrary.speedSha256(for: profile))
            } else {
                XCTAssertNil(FirmwareLibrary.speedAsset(for: profile))
                XCTAssertNil(FirmwareLibrary.speedSha256(for: profile))
            }
        }
        XCTAssertNil(FirmwareLibrary.stockAsset(for: "未知"))
    }

    func testTFTProfiles() {
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mzMixV1))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.f2z110))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mz3_30))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mzMax2025))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.fz330))
        XCTAssertTrue(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.fz3_110))
        XCTAssertEqual(FirmwareLibrary.tftAsset(for: FirmwareLibrary.fz330), FirmwareLibrary.mz3TftStockAsset)
        XCTAssertEqual(FirmwareLibrary.tftAsset(for: FirmwareLibrary.fz3_110), FirmwareLibrary.mz3TftStockAsset)
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.f2z110Max))
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.cz90))
    }

    func testNewFirmwareVariants() {
        // 上游 v2.9.x：NZMIX 原厂回退到 V1.3.14，并新增紫色爆闪包。
        XCTAssertEqual(FirmwareLibrary.stockAsset(for: FirmwareLibrary.nzMix), FirmwareLibrary.nzMixStockAsset)
        XCTAssertEqual(FirmwareLibrary.speedAsset(for: FirmwareLibrary.nzMix), FirmwareLibrary.nzMixDisplayAsset)
        XCTAssertEqual(FirmwareLibrary.nzMixBoostAsset(for: FirmwareLibrary.nzMix), FirmwareLibrary.nzMixBoostAsset)
        XCTAssertNil(FirmwareLibrary.nzMixBoostAsset(for: FirmwareLibrary.mzMixV1))
        XCTAssertEqual(FirmwareLibrary.nzMixBoostAsset, "NZMIX_DIS_ThirdParty_PurpleStrobe.bin")
        XCTAssertEqual(FirmwareLibrary.nzMixBoostSha256,
                       "6066979f355701cf663248c2269c828cb62013d2e1369154fe588c48b19c8747")
        // F90M 现在提供原厂包。
        XCTAssertEqual(FirmwareLibrary.stockAsset(for: FirmwareLibrary.f90m), FirmwareLibrary.f90mStockAsset)
        XCTAssertEqual(FirmwareLibrary.stockSha256(for: FirmwareLibrary.f90m),
                       "f81b55eac73154d1d172dd04fd499adad5d2af99d95bb5639476117db5721e17")
        // VZ MIX / MZ1 30 / MMax110MK2。
        XCTAssertEqual(FirmwareLibrary.stockAsset(for: FirmwareLibrary.vzMix), FirmwareLibrary.vzMixStockAsset)
        XCTAssertEqual(FirmwareLibrary.speedAsset(for: FirmwareLibrary.vzMix), FirmwareLibrary.vzMixSpeedAsset)
        XCTAssertEqual(FirmwareLibrary.disEncryptedSize(for: FirmwareLibrary.vzMix), 99_888)
        XCTAssertEqual(FirmwareLibrary.speedAsset(for: FirmwareLibrary.mz1_30), FirmwareLibrary.mz1SpeedAsset)
        XCTAssertEqual(FirmwareLibrary.disEncryptedSize(for: FirmwareLibrary.mz1_30), 367_104)
        XCTAssertEqual(FirmwareLibrary.stockAsset(for: FirmwareLibrary.mmax110Mk2),
                       FirmwareLibrary.mmax110Mk2StockAsset)
        XCTAssertFalse(FirmwareLibrary.hasSpeedFirmware(FirmwareLibrary.mmax110Mk2))
        XCTAssertEqual(FirmwareLibrary.disEncryptedSize(for: FirmwareLibrary.mmax110Mk2), 434_656)
        // TFT 菜单固件 v19.4。
        XCTAssertEqual(FirmwareLibrary.mzMixTftMenuEncryptedSize, 1_812_784)
        XCTAssertEqual(FirmwareLibrary.mzMixTftMenuSha256,
                       "3fe2124b494fe8e9a001c9b6fc512995f04c1e97057f73c4704e0db46cd1bed0")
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
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.nzMix))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.f90m))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.vzMix))
        XCTAssertTrue(FirmwareLibrary.isThirdPartySpeedProfile(FirmwareLibrary.mz1_30))
    }

    func testLightingSettingsScope() {
        XCTAssertTrue(FirmwareLibrary.hasLightingSettings(FirmwareLibrary.mzMixV1))
        XCTAssertFalse(FirmwareLibrary.hasLightingSettings(FirmwareLibrary.fz330))
        // 上游 v2.9.x 的 MZMIX2024 DIS v14 TFT R4。
        XCTAssertEqual(FirmwareLibrary.lightingFirmwareEncryptedSize, 392_968)
        XCTAssertEqual(FirmwareLibrary.lightingFirmwareSha256,
                       "77c36de59ecd2dcea6e660bf70fddbd4611982922536879fa5ba96feeff4fd5c")
        XCTAssertEqual(FirmwareLibrary.lightingFirmwareAsset,
                       "DIS_v601_v4_Lighting_BLE_v14_Settings_TFT_R4_blueEncrypt.bin")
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
        // MZ110 无 TFT / 救砖资产。
        XCTAssertFalse(FirmwareLibrary.hasTftFirmware(FirmwareLibrary.mz110_25))
        XCTAssertNil(FirmwareLibrary.rescueAsset(for: FirmwareLibrary.mz110_25))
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
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.mzMixTftMenuSha256, tft: true),
            "MZMIX2024 TFT 菜单固件 v19.4"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.nzMixDisplaySha256, tft: false),
            "NZMIX DIS V1.3.14 第三方显示固件"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.nzMixBoostSha256, tft: false),
            "NZMIX DIS 加速紫色爆闪解25（第三方用户上传）"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.mz1SpeedSha256, tft: false),
            "MZ1 30 DIS v2.0.4 解速 + KW（第三方用户上传）"
        )
        XCTAssertEqual(
            FirmwareLibrary.recommendedFirmwareLabel(sha256: FirmwareLibrary.mmax110Mk2StockSha256, tft: false),
            "MMax110MK2 DIS 原厂"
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
