import Foundation

/// 1:1 port of the firmware constants and selection helpers from
/// `VehicleHandshakeActivity` (the Android tool kept them as private static
/// fields; they live here so they can be tested).
public enum FirmwareLibrary {
    // MARK: - Firmware profile names (Android: FIRMWARE_*)

    public static let mzMixV1 = "MZMIX2024"
    public static let mzMixV2 = "未测试固件"
    public static let mzMax2025 = "MZMAX2025"
    public static let mz3_30 = "MZ3 30"
    public static let mmax2_110P = "Mmax2 110P"
    public static let mzMix25 = "MZ MIX 25"
    public static let mz110_25 = "MZ110 2025"
    public static let f2z110 = "F2z 110"
    public static let f2z110Max = "F2z 110 Max"
    public static let fz330 = "FZ330"
    public static let cz90 = "Cz90"

    public static let profiles = [mzMixV1, mzMixV2, mzMax2025, mz3_30, mmax2_110P,
                                  mzMix25, mz110_25, f2z110, f2z110Max, fz330, cz90]

    // MARK: - Assets and hashes

    public static let disStockAsset = "DIS_WMDLB25FKA0960_v601_blueEncrypt.bin"
    public static let disStockSha256 = "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5"
    public static let disSpeedAsset = "DIS_WMDLB25FKA0960_v601_speed.bin"
    public static let disSpeedSha256 = "896707acff852ba2c8902ad6c9b424690130e72b3b2f5094ea0f0b3939b99973"
    public static let disUnlockVoltageV1Asset = "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v1_blueEncrypt.bin"
    public static let disUnlockVoltageV1Sha256 = "aa3f4c55aab061a9b5f76fc685369572c4e5a19d352325501c93997c66763260"
    public static let disUnlockVoltageV2Asset = "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v2_index33_blueEncrypt.bin"
    public static let disUnlockVoltageV2Sha256 = "eefcb3c7a4a13f295e041a79b0ff09ac0cc434e37a0f8db7102446c5ae1c74dc"
    public static let disStockVoltageV1Asset = "DIS_WMDLB25FKA0960_v601_time_voltage_v1_blueEncrypt.bin"
    public static let disStockVoltageV1Sha256 = "406b2d3bc67ca73159d2308975d3db827d80671427859fbf133c3147034d803a"
    public static let disStockVoltageV2Asset = "DIS_WMDLB25FKA0960_v601_time_voltage_v2_index33_blueEncrypt.bin"
    public static let disStockVoltageV2Sha256 = "9374be930b5c176270a3c2e0001a9fbfe8b1ac5095c890a1db170822beaf23e5"
    public static let disEncryptedSize = 385_024

    public static let mz3OriginalAsset = "MZ3_30_original.bin"
    public static let mz3OriginalSha256 = "05ce8df3d7e987291254e627da1e5dcac31f27fdbb03bb125ce5d23c099cd1ac"
    public static let mz3SpeedAsset = "MZ3_30_speed.bin"
    public static let mz3SpeedSha256 = "120cae28f60ea52fcf0f595800867916f84127822aebfc741eb09438649a6d24"
    public static let mz3EncryptedSize = 418_104
    /// MZ3 30 可控速度显示 DIS：默认不解锁，DIS[0xFE] 实时开关。
    public static let mz3ToggleAsset = "MZ3_30_speed_toggle.bin"
    public static let mz3ToggleSha256 = "2525ee29e400560ed312f5c793b0e392b3385cfd13959441069f72be44a22919"
    public static let mz3ToggleEncryptedSize = 418_160
    /// MZ3 30 TFT v607：原厂 / 彩蛋（车机菜单可控速度开关）。
    public static let mz3TftStockAsset = "MZ3_30_TFT_v607_stock.bin"
    public static let mz3TftStockSha256 = "3b5a729d2f7977b278bd0588fa9f93934cd593255ccc00df68ff369f127c4034"
    public static let mz3TftStockEncryptedSize = 4_019_008
    public static let mz3TftEggAsset = "MZ3_30_TFT_v607_egg.bin"
    public static let mz3TftEggSha256 = "7f2810f16761186f21523a213d3c5a3bdf3430c1408f0dd57ff5a4ada0223d93"
    public static let mz3TftEggEncryptedSize = 3_891_272

    public static let mmax2StockAsset = "MMAX2_110P_stock.bin"
    public static let mmax2StockSha256 = "412b037f2ddc043316cfb90625535be7cca685c630ff4b65d0d29f38c536d28c"
    public static let mmax2SpeedAsset = "MMAX2_110P_speed.bin"
    public static let mmax2SpeedSha256 = "0e463517e5e06d547525681e459807b21bc81496dd5c38d7d322e5e330a82641"
    public static let mmax2EncryptedSize = 431_312

    public static let mzMix25StockAsset = "MZMIX25_stock.bin"
    public static let mzMix25StockSha256 = "10c06f9fb2fafeeefa9d6b5b5f2a23a571afa5b0392d961de9343c7299b835fe"
    public static let mzMix25SpeedAsset = "MZMIX25_speed.bin"
    public static let mzMix25SpeedSha256 = "c0023c8fbddc0ad9cc258203511becc8228633adf437f8a322c0b1369bc519bc"
    public static let mzMix25EncryptedSize = 412_736

    // MZ110 2025（2PDD，锂电版 MzMIX 25）：硬件与 MzMIX 25 高度一致，
    // 复用其原厂 / 解速资产；已在 MZ110 实车验证，原厂 / 解速均可成功刷入。
    public static let mz110StockAsset = mzMix25StockAsset
    public static let mz110StockSha256 = mzMix25StockSha256
    public static let mz110SpeedAsset = mzMix25SpeedAsset
    public static let mz110SpeedSha256 = mzMix25SpeedSha256
    public static let mz110EncryptedSize = mzMix25EncryptedSize

    public static let tftStockAsset = "TFT_Z019CYX25E8C8297_v341_blueEncrypt.bin"
    public static let tftStockSha256 = "6610f143cc2c11b0ede7815db923e775f0751aea42653995b7eb063c02583bfa"
    public static let tftEncryptedSize = 1_791_280

    // F2z 110（v865）：TFT v342、原厂、救砖、解速。
    // 资源文件名沿用上游的 110MAX 前缀，但只归属 F2z 110 方案。
    public static let f2z110TftAsset = "F2Z_110MAX_TFT_v342.bin"
    public static let f2z110TftSha256 = "65973f1858607d63f0a0f2e98580fcb1f835e1afc5280c5bcfcae788775acfc1"
    public static let f2z110TftEncryptedSize = 1_791_552
    public static let f2z110StockAsset = "F2Z_DIS_v865_stock.bin"
    public static let f2z110StockSha256 = "67550fb0783ce6d202b0437d656d4a0c5049b34d567785166303061c66bea9d4"
    public static let f2z110RescueAsset = "F2Z_DIS_v865_rescue.bin"
    public static let f2z110RescueSha256 = "3737f0a709b95820035c4f44ec458784eaab8545e5068dded0aa653a5baf72c9"
    public static let f2z110SpeedAsset = "F2Z_DIS_v865_25.bin"
    public static let f2z110SpeedSha256 = "8ada27246f41818f41cc9333c0eff4798119b578fa7abb0e6c61165f21861672"
    public static let f2z110EncryptedSize = 412_840

    // F2z 110 Max（v2401）：无 TFT、无救砖资产。
    public static let f2z110MaxStockAsset = "F2Z_110MAX_DIS_2401_stock.bin"
    public static let f2z110MaxStockSha256 = "d75f06bab03a5d5c774066b00f5dfb3878c66dee5dfe8e1d795459dbad4740f2"
    public static let f2z110MaxSpeedAsset = "F2Z_110MAX_DIS_2401_speed.bin"
    public static let f2z110MaxSpeedSha256 = "30f8b20f906e0fbe3b8988970099cb7aa4873ebe4c53358f57671ee8e0fb37e0"
    public static let f2z110MaxEncryptedSize = 423_320

    // FZ330 DIS 61358（识别码 36DC）：无 TFT、无救砖资产。
    public static let fz330StockAsset = "FZ330_DIS_61358_stock.bin"
    public static let fz330StockSha256 = "87b9c481a582a1d8f7ee98728470778fda569b98ef75d44415e075ffdbc2d86d"
    public static let fz330SpeedAsset = "FZ330_DIS_61358_speed_v4.bin"
    public static let fz330SpeedSha256 = "911364703f9833233b3b25f21ce02428cae53942d85f029fe1f1bcb85bf0f7f0"
    public static let fz330EncryptedSize = 404_728

    // Cz90 DIS v1323（识别码 0MDA）：第三方解速方案。
    public static let cz90StockAsset = "CZ90_DIS_v1323_stock.bin"
    public static let cz90StockSha256 = "9d214c1871fc2f4217e8e72eb7333d0ec6d1dfb6f70e89661e22c0fe2106c88d"
    public static let cz90SpeedAsset = "CZ90_DIS_v1323_speed.bin"
    public static let cz90SpeedSha256 = "657e0498c52c3b9372eb41b84afc8543b04ec82545c63aaaa23d6df0c9bae927"
    public static let cz90EncryptedSize = 438_024

    // MZMAX2025：候选 DIS（未测试），原厂恢复复用 MZ MIX 25 资产。
    public static let mzMax2025CandidateAsset = "MZMAX2025_DIS_candidate.bin"
    public static let mzMax2025CandidateSha256 = "1193810dc6e84fab9ebcdbff7bb91c771389c7f80ccad8a0d03e89953274480b"
    public static let mzMax2025CandidateSize = 412_736

    /// MZMIX2024 独立灯效（P 档 / 行车灯）所需 DIS 固件 v7。
    public static let lightingFirmwareAsset = "DIS_v601_v4_Lighting_BLE_v7_blueEncrypt.bin"
    public static let lightingFirmwareSha256 = "86c6906a5bc358d158902eb5a68ec6f907bdede15a8ec4c1679dd892b9a1691f"
    public static let lightingFirmwareEncryptedSize = 392_968

    // MARK: - Profile predicates (Android: isMzMixProfile ...)

    public static func isMzMixProfile(_ firmware: String) -> Bool {
        firmware == mzMixV1 || firmware == mzMixV2
    }

    public static func isMz3Profile(_ firmware: String) -> Bool { firmware == mz3_30 }

    public static func isMmax2Profile(_ firmware: String) -> Bool { firmware == mmax2_110P }

    public static func isMzMix25Profile(_ firmware: String) -> Bool { firmware == mzMix25 }

    public static func isMz110Profile(_ firmware: String) -> Bool { firmware == mz110_25 }

    public static func isF2z110Profile(_ firmware: String) -> Bool { firmware == f2z110 }

    public static func isF2z110MaxProfile(_ firmware: String) -> Bool { firmware == f2z110Max }

    public static func isF2zProfile(_ firmware: String) -> Bool {
        isF2z110Profile(firmware) || isF2z110MaxProfile(firmware)
    }

    public static func isFz330Profile(_ firmware: String) -> Bool { firmware == fz330 }

    public static func isMzMax2025Profile(_ firmware: String) -> Bool { firmware == mzMax2025 }

    public static func isCz90Profile(_ firmware: String) -> Bool { firmware == cz90 }

    /// 独立灯光设置只对 MZMIX2024（DIS v601）生效。
    public static func hasLightingSettings(_ firmware: String) -> Bool {
        firmware == mzMixV1
    }

    public static func isThirdPartySpeedProfile(_ firmware: String) -> Bool {
        isMmax2Profile(firmware) || isMzMix25Profile(firmware) || isMz110Profile(firmware)
            || isCz90Profile(firmware) || isMzMax2025Profile(firmware)
    }

    public static func hasTftFirmware(_ firmware: String) -> Bool {
        isMzMixProfile(firmware) || isF2z110Profile(firmware)
            || isMz3Profile(firmware) || isMzMax2025Profile(firmware)
    }

    /// MZ3 30 专属：可控速度显示 DIS 与彩蛋 TFT。
    public static func supportsMz3SpeedToggle(_ firmware: String) -> Bool {
        isMz3Profile(firmware)
    }

    public static func operationProfileLabel(_ firmware: String) -> String {
        if isMmax2Profile(firmware) { return "Mmax2 110P v6.4.1" }
        if isMzMix25Profile(firmware) { return "MZ MIX 25 v3.1.5" }
        if isMz110Profile(firmware) { return "MZ110 2025 v3.1.5（复用 MZ MIX 25）" }
        if isMz3Profile(firmware) { return "MZ3 30" }
        if isF2z110MaxProfile(firmware) { return "F2z 110 Max v2401" }
        if isF2z110Profile(firmware) { return "F2z 110 v865" }
        if isFz330Profile(firmware) { return "FZ330 DIS 61358" }
        if isCz90Profile(firmware) { return "Cz90 DIS v1323" }
        if isMzMax2025Profile(firmware) { return "MZMAX2025 DIS v3.1.5（候选）" }
        return "MZMIX2024"
    }

    // MARK: - Asset selection

    public static func stockAsset(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mzMix25StockAsset }
        if isMz3Profile(firmware) { return mz3OriginalAsset }
        if isMmax2Profile(firmware) { return mmax2StockAsset }
        if isMzMix25Profile(firmware) { return mzMix25StockAsset }
        if isMz110Profile(firmware) { return mz110StockAsset }
        if isF2z110MaxProfile(firmware) { return f2z110MaxStockAsset }
        if isF2z110Profile(firmware) { return f2z110StockAsset }
        if isFz330Profile(firmware) { return fz330StockAsset }
        if isCz90Profile(firmware) { return cz90StockAsset }
        if isMzMixProfile(firmware) { return disStockAsset }
        return nil
    }

    public static func stockSha256(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mzMix25StockSha256 }
        if isMz3Profile(firmware) { return mz3OriginalSha256 }
        if isMmax2Profile(firmware) { return mmax2StockSha256 }
        if isMzMix25Profile(firmware) { return mzMix25StockSha256 }
        if isMz110Profile(firmware) { return mz110StockSha256 }
        if isF2z110MaxProfile(firmware) { return f2z110MaxStockSha256 }
        if isF2z110Profile(firmware) { return f2z110StockSha256 }
        if isFz330Profile(firmware) { return fz330StockSha256 }
        if isCz90Profile(firmware) { return cz90StockSha256 }
        if isMzMixProfile(firmware) { return disStockSha256 }
        return nil
    }

    public static func speedAsset(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mzMax2025CandidateAsset }
        if isMz3Profile(firmware) { return mz3SpeedAsset }
        if isMmax2Profile(firmware) { return mmax2SpeedAsset }
        if isMzMix25Profile(firmware) { return mzMix25SpeedAsset }
        if isMz110Profile(firmware) { return mz110SpeedAsset }
        if isF2z110MaxProfile(firmware) { return f2z110MaxSpeedAsset }
        if isF2z110Profile(firmware) { return f2z110SpeedAsset }
        if isFz330Profile(firmware) { return fz330SpeedAsset }
        if isCz90Profile(firmware) { return cz90SpeedAsset }
        if isMzMixProfile(firmware) { return disSpeedAsset }
        return nil
    }

    public static func speedSha256(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mzMax2025CandidateSha256 }
        if isMz3Profile(firmware) { return mz3SpeedSha256 }
        if isMmax2Profile(firmware) { return mmax2SpeedSha256 }
        if isMzMix25Profile(firmware) { return mzMix25SpeedSha256 }
        if isMz110Profile(firmware) { return mz110SpeedSha256 }
        if isF2z110MaxProfile(firmware) { return f2z110MaxSpeedSha256 }
        if isF2z110Profile(firmware) { return f2z110SpeedSha256 }
        if isFz330Profile(firmware) { return fz330SpeedSha256 }
        if isCz90Profile(firmware) { return cz90SpeedSha256 }
        if isMzMixProfile(firmware) { return disSpeedSha256 }
        return nil
    }

    public static func disEncryptedSize(for firmware: String) -> Int? {
        if isMzMax2025Profile(firmware) { return mzMax2025CandidateSize }
        if isMz3Profile(firmware) { return mz3EncryptedSize }
        if isMmax2Profile(firmware) { return mmax2EncryptedSize }
        if isMzMix25Profile(firmware) { return mzMix25EncryptedSize }
        if isMz110Profile(firmware) { return mz110EncryptedSize }
        if isF2z110MaxProfile(firmware) { return f2z110MaxEncryptedSize }
        if isF2z110Profile(firmware) { return f2z110EncryptedSize }
        if isFz330Profile(firmware) { return fz330EncryptedSize }
        if isCz90Profile(firmware) { return cz90EncryptedSize }
        if isMzMixProfile(firmware) { return disEncryptedSize }
        return nil
    }

    /// F2Z 救砖包只属于 F2z 110（外层 RAW MZMIXVC1，内部仍是 v865 载荷）。
    public static func rescueAsset(for firmware: String) -> String? {
        isF2z110Profile(firmware) ? f2z110RescueAsset : nil
    }

    public static func rescueSha256(for firmware: String) -> String? {
        isF2z110Profile(firmware) ? f2z110RescueSha256 : nil
    }

    // MARK: - TFT assets

    public static func tftAsset(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mz3TftStockAsset }
        if isMz3Profile(firmware) { return mz3TftStockAsset }
        if isF2z110Profile(firmware) { return f2z110TftAsset }
        if isMzMixProfile(firmware) { return tftStockAsset }
        return nil
    }

    public static func tftSha256(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) { return mz3TftStockSha256 }
        if isMz3Profile(firmware) { return mz3TftStockSha256 }
        if isF2z110Profile(firmware) { return f2z110TftSha256 }
        if isMzMixProfile(firmware) { return tftStockSha256 }
        return nil
    }

    public static func tftEncryptedSize(for firmware: String) -> Int? {
        if isMzMax2025Profile(firmware) { return mz3TftStockEncryptedSize }
        if isMz3Profile(firmware) { return mz3TftStockEncryptedSize }
        if isF2z110Profile(firmware) { return f2z110TftEncryptedSize }
        if isMzMixProfile(firmware) { return tftEncryptedSize }
        return nil
    }

    /// MZ3 30 彩蛋 TFT（车机菜单「彩蛋功能」开关，需配套可控速度 DIS 固件）。
    public static func mz3TftEggAsset(for firmware: String) -> String? {
        isMz3Profile(firmware) ? mz3TftEggAsset : nil
    }

    public static func mz3TftEggSha256(for firmware: String) -> String? {
        isMz3Profile(firmware) ? mz3TftEggSha256 : nil
    }

    public static func mz3TftEggEncryptedSize(for firmware: String) -> Int? {
        isMz3Profile(firmware) ? mz3TftEggEncryptedSize : nil
    }

    /// `voltageAssetForSelection(boolean stock)`: only the two MzMIX profiles
    /// have time/voltage variants; V1 is the "MZMIX2024" profile and V2 the
    /// "未测试固件" profile.
    public static func voltageAsset(for firmware: String, stock: Bool) -> String? {
        switch firmware {
        case mzMixV1: return stock ? disStockVoltageV1Asset : disUnlockVoltageV1Asset
        case mzMixV2: return stock ? disStockVoltageV2Asset : disUnlockVoltageV2Asset
        default: return nil
        }
    }

    public static func voltageSha256(for firmware: String, stock: Bool) -> String? {
        switch firmware {
        case mzMixV1: return stock ? disStockVoltageV1Sha256 : disUnlockVoltageV1Sha256
        case mzMixV2: return stock ? disStockVoltageV2Sha256 : disUnlockVoltageV2Sha256
        default: return nil
        }
    }

    // MARK: - Serial based auto selection (Android: selectFirmwareForVehicle)

    public static func profile(forSerial serial: String?) -> String? {
        guard let serial, serial.count >= 4 else { return nil }
        switch String(serial.prefix(4)).uppercased() {
        case "0WDA": return mzMixV2
        case "4LDA", "4LDB": return mz3_30
        case "2PDE": return mzMix25
        case "2PDD": return mz110_25
        case "1RDA", "1RDF": return mmax2_110P
        case "0KDK": return f2z110
        case "36DC": return fz330
        case "0MDA": return cz90
        default: return nil
        }
    }

    // MARK: - Known hashes (Android: recommendedFirmwareLabel / isRemovedTftFirmware)

    public static func recommendedFirmwareLabel(sha256: String, tft: Bool) -> String? {
        let value = sha256.lowercased()
        if tft {
            switch value {
            case tftStockSha256: return "TFT 原厂 v341"
            case f2z110TftSha256: return "F2z 110 TFT v342"
            case mz3TftStockSha256: return "MZ3 30 TFT v607 原厂"
            case mz3TftEggSha256: return "MZ3 30 TFT v607 彩蛋功能"
            default: return nil
            }
        }
        switch value {
        case disStockSha256: return "DIS 原厂 v601"
        case disSpeedSha256: return "DIS 速度解锁固件"
        case disStockVoltageV1Sha256: return "DIS 原厂 + 时间电压 V1"
        case disUnlockVoltageV1Sha256: return "DIS 显示解锁 + 时间电压 V1"
        case disStockVoltageV2Sha256: return "DIS 原厂 + 时间电压 V2"
        case disUnlockVoltageV2Sha256: return "DIS 显示解锁 + 时间电压 V2"
        case mmax2StockSha256: return "Mmax2 110P v6.4.1 原厂"
        case mmax2SpeedSha256: return "Mmax2 110P v6.4.1 第三方解速"
        case mzMix25StockSha256: return "MZ MIX 25 v3.1.5 原厂"
        case mzMix25SpeedSha256: return "MZ MIX 25 v3.1.5 第三方解速"
        case f2z110MaxStockSha256: return "F2z 110 Max DIS 2401 原厂"
        case f2z110MaxSpeedSha256: return "F2z 110 Max DIS 2401 解速"
        case fz330StockSha256: return "FZ330 DIS 61358 原厂"
        case fz330SpeedSha256: return "FZ330 DIS 61358 解速 v4"
        case mz3OriginalSha256: return "MZ3 30 DIS 原厂"
        case mz3SpeedSha256: return "MZ3 30 DIS 解速固件"
        case mz3ToggleSha256: return "MZ3 30 可控速度显示固件"
        case cz90StockSha256: return "Cz90 DIS v1323 原厂"
        case cz90SpeedSha256: return "Cz90 DIS v1323 解速"
        case mzMax2025CandidateSha256: return "MZMAX2025 候选 DIS（未测试）"
        default: return nil
        }
    }

    public static let removedTftShas: Set<String> = [
        "118da1b5c89878569c3b4229da0189fb0aa76cfa2024732cd48f87e06ab3772b",
        "307c516bbffe4619661948175d943a4b8e32e494b2f229700e60fc4a478266c9",
        "f5c44dda8567b282472304ea97029e3a687de30df9f527a8e92e6b085e040389"
    ]

    public static func isRemovedTftFirmware(sha256: String) -> Bool {
        removedTftShas.contains(sha256.lowercased())
    }

    public static func assetURL(_ name: String, in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: name, withExtension: nil)
    }
}
