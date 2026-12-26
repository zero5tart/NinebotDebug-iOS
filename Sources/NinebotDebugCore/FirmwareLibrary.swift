import Foundation

/// 1:1 port of the firmware constants and selection helpers from
/// `VehicleHandshakeActivity` (the Android tool kept them as private static
/// fields; they live here so they can be tested).
public enum FirmwareLibrary {
    // MARK: - Firmware profile names (Android: FIRMWARE_*)

    public static let mzMixV1 = "MZMIX2024"
    public static let mzMax2025 = "MZMAX2025"
    public static let mz3_30 = "MZ3 30"
    public static let mmax2_110P = "Mmax2 110P"
    public static let mmax110Mk2 = "MMax110MK2"
    public static let mzMix25 = "MZ MIX 25"
    public static let mz110_25 = "MZ110 2025"
    public static let f2z110 = "F2z 110"
    public static let f2z110Max = "F2z 110 Max"
    public static let fz330 = "FZ330"
    public static let fz3_110 = "Fz3 110"
    public static let cz90 = "Cz90"
    public static let nzMix = "NZMIX"
    public static let f90m = "F90M / Fz110 / 老款 FZMix"
    public static let vzMix = "VZ MIX"
    public static let mz1_30 = "MZ1 30"

    public static let profiles = [mzMixV1, mzMax2025, mz3_30, fz330, fz3_110,
                                  mmax2_110P, mmax110Mk2, mzMix25, mz110_25,
                                  f2z110, f2z110Max, cz90, nzMix, f90m,
                                  vzMix, mz1_30]

    // MARK: - Assets and hashes

    public static let disStockAsset = "DIS_WMDLB25FKA0960_v601_blueEncrypt.bin"
    public static let disStockSha256 = "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5"
    public static let disSpeedAsset = "DIS_WMDLB25FKA0960_v601_speed.bin"
    public static let disSpeedSha256 = "896707acff852ba2c8902ad6c9b424690130e72b3b2f5094ea0f0b3939b99973"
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
    /// MZMIX2024 TFT v341 菜单固件 v19.4（电压/电流/功率 + 车辆设置）。
    /// 必须与 DIS v14 TFT R4 配套刷写，否则设置菜单无法通讯。
    public static let mzMixTftMenuAsset = "TFT_Z019CYX25E8C8297_v341_practical_v19_4_blueEncrypt.bin"
    public static let mzMixTftMenuSha256 = "3fe2124b494fe8e9a001c9b6fc512995f04c1e97057f73c4704e0db46cd1bed0"
    public static let mzMixTftMenuEncryptedSize = 1_812_784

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

    // FZ330 DIS 61358（识别码 36DC）：TFT 复用 v607 原厂包，无救砖资产。
    public static let fz330StockAsset = "FZ330_DIS_61358_stock.bin"
    public static let fz330StockSha256 = "87b9c481a582a1d8f7ee98728470778fda569b98ef75d44415e075ffdbc2d86d"
    public static let fz330SpeedAsset = "FZ330_DIS_61358_speed_v4.bin"
    public static let fz330SpeedSha256 = "911364703f9833233b3b25f21ce02428cae53942d85f029fe1f1bcb85bf0f7f0"
    public static let fz330EncryptedSize = 404_728

    // Fz3 110 DIS v14.1.11（识别码 36DB），TFT 复用 v607 原厂包。
    public static let fz3StockAsset = "FZ3_110_DIS_v14_1_11_stock.bin"
    public static let fz3StockSha256 = "6517df9504977b51fd071415f57978ce337fef766abdae7f0cdf4d25277c25d4"
    public static let fz3SpeedAsset = "FZ3_110_DIS_v14_1_11_speed.bin"
    public static let fz3SpeedSha256 = "50e9ca9994b63bfc79838fe1b64b61970be5cf5f5dddf9264849f0616ccc720e"
    public static let fz3EncryptedSize = 412_776

    // Cz90 DIS v1323（识别码 0MDA）：第三方解速方案。
    public static let cz90StockAsset = "CZ90_DIS_v1323_stock.bin"
    public static let cz90StockSha256 = "9d214c1871fc2f4217e8e72eb7333d0ec6d1dfb6f70e89661e22c0fe2106c88d"
    public static let cz90SpeedAsset = "CZ90_DIS_v1323_speed.bin"
    public static let cz90SpeedSha256 = "657e0498c52c3b9372eb41b84afc8543b04ec82545c63aaaa23d6df0c9bae927"
    public static let cz90EncryptedSize = 438_024

    // NZMIX V1.3.14：第三方用户上传，格式与目标板兼容性尚未实车验证。
    public static let nzMixStockAsset = "NZMIX_DIS_v314_stock.bin"
    public static let nzMixStockSha256 = "3ac421aebd2fadc6026a8daa559b51108f7b76c91d9940c55c7da5866c98d380"
    public static let nzMixDisplayAsset = "NZMIX_DIS_v314_displayv4.bin"
    public static let nzMixDisplaySha256 = "d074a84e0ce663bb2f620964222ac7c4d69b177df6d53a136374b70f42503d67"
    /// 第三方「加速紫色爆闪解25」固件，与解速包共用板型尺寸。
    public static let nzMixBoostAsset = "NZMIX_DIS_ThirdParty_PurpleStrobe.bin"
    public static let nzMixBoostSha256 = "6066979f355701cf663248c2269c828cb62013d2e1369154fe588c48b19c8747"
    public static let nzMixBoostLabel = "加速紫色爆闪解25"
    public static let nzMixEncryptedSize = 102_408

    // F90M / 老款 FZMix DIS V2.5.11：第三方上传，原厂与解速均提供。
    public static let f90mStockAsset = "F90M_DIS_v2_5_11_stock.bin"
    public static let f90mStockSha256 = "f81b55eac73154d1d172dd04fd499adad5d2af99d95bb5639476117db5721e17"
    public static let f90mSpeedAsset = "F90M_DIS_v2_5_11_speed.bin"
    public static let f90mSpeedSha256 = "a55c25797249abb41282b1095c1d096d46562d8d8e8e663c3e4d99c56ea9a12c"
    public static let f90mEncryptedSize = 103_688

    // VZ MIX DIS v3.2.7（第三方用户上传）：原厂 + 解速。
    public static let vzMixStockAsset = "VZMIX_DIS_v3_2_7_stock.bin"
    public static let vzMixStockSha256 = "c6fec3c61b19a26b4b8e0c13e858a9d1d9ef21780ac816309944a8869b08734c"
    public static let vzMixSpeedAsset = "VZMIX_DIS_v3_2_7_speed.bin"
    public static let vzMixSpeedSha256 = "99d1da481d9b840d6dc93832f6f8b0e861500fe8c97161cdbf709e387fe23e62"
    public static let vzMixEncryptedSize = 99_888

    // MZ1 30 DIS v2.0.4（第三方用户上传）：原厂 + 解速 KW 固件。
    public static let mz1StockAsset = "MZ1_30_DIS_v2_0_4_stock.bin"
    public static let mz1StockSha256 = "01f9ae9a0d97ad2ec249cd91a7e3d6f72966a82d85221165a961a26fa35de80b"
    public static let mz1SpeedAsset = "MZ1_30_DIS_v2_0_4_speed_kw.bin"
    public static let mz1SpeedSha256 = "af40988b50df9ca53ca9f7d3587661e673ca4394d25ab6a44b678f5dbd1028d5"
    public static let mz1EncryptedSize = 367_104

    // MMax110 Mk2（2VDA，第三方用户上传）：只有原厂包，暂无独立解速固件。
    public static let mmax110Mk2StockAsset = "MMAX110_MK2_stock.bin"
    public static let mmax110Mk2StockSha256 = "ebfda3f868fcdd394e24c63cf28a8d69da78b1d9cd8ca5d5e1b7e5a50c9cbb86"
    public static let mmax110Mk2EncryptedSize = 434_656

    // MZMAX2025：候选 DIS（未测试），原厂恢复复用 MZ MIX 25 资产。
    public static let mzMax2025CandidateAsset = "MZMAX2025_DIS_candidate.bin"
    public static let mzMax2025CandidateSha256 = "1193810dc6e84fab9ebcdbff7bb91c771389c7f80ccad8a0d03e89953274480b"
    public static let mzMax2025CandidateSize = 412_736

    /// MZMIX2024 DIS v14 TFT R4：独立灯效、可调爆闪、0xF7 显示修复，
    /// 并作为 TFT 菜单固件 v19.4 的配套 DIS（车辆设置通讯）。
    public static let lightingFirmwareAsset = "DIS_v601_v4_Lighting_BLE_v14_Settings_TFT_R4_blueEncrypt.bin"
    public static let lightingFirmwareSha256 = "77c36de59ecd2dcea6e660bf70fddbd4611982922536879fa5ba96feeff4fd5c"
    public static let lightingFirmwareEncryptedSize = 392_968

    /// F2z 110 Max DIS 2401 灯效底包（版本六明文镜像），由 App 改写参数后重新加密生成固件包。
    public static let f2zLightingBaseAsset = "F2Z_110MAX_DIS_2401_lighting_base.bin"
    public static let f2zLightingBaseSha256 = "eee3fe2abb4b8f6d9bfd48ee614c2651f0749c97040eb074fe95f327917fedaa"
    public static let f2zLightingBaseSize = 430_156

    // MARK: - Profile predicates (Android: isMzMixProfile ...)

    public static func isMzMixProfile(_ firmware: String) -> Bool {
        firmware == mzMixV1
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

    public static func isFz3Profile(_ firmware: String) -> Bool { firmware == fz3_110 }

    public static func isNzMixProfile(_ firmware: String) -> Bool { firmware == nzMix }

    public static func isF90mProfile(_ firmware: String) -> Bool { firmware == f90m }

    public static func isMmax110Mk2Profile(_ firmware: String) -> Bool { firmware == mmax110Mk2 }

    public static func isVzMixProfile(_ firmware: String) -> Bool { firmware == vzMix }

    public static func isMz1Profile(_ firmware: String) -> Bool { firmware == mz1_30 }

    /// MMax110 Mk2 只有原厂包，没有独立的解速固件。
    public static func hasSpeedFirmware(_ firmware: String) -> Bool {
        !isMmax110Mk2Profile(firmware)
    }

    /// 独立灯光设置只对 MZMIX2024（DIS v601）生效。
    public static func hasLightingSettings(_ firmware: String) -> Bool {
        firmware == mzMixV1
    }

    public static func isThirdPartySpeedProfile(_ firmware: String) -> Bool {
        isMmax2Profile(firmware) || isMzMix25Profile(firmware) || isMz110Profile(firmware)
            || isCz90Profile(firmware) || isMzMax2025Profile(firmware)
            || isNzMixProfile(firmware) || isF90mProfile(firmware)
            || isVzMixProfile(firmware) || isMz1Profile(firmware)
    }

    public static func hasTftFirmware(_ firmware: String) -> Bool {
        isMzMixProfile(firmware) || isF2z110Profile(firmware)
            || isMz3Profile(firmware) || isMzMax2025Profile(firmware)
            || isFz330Profile(firmware) || isFz3Profile(firmware)
    }

    /// MZ3 30 专属：可控速度显示 DIS 与彩蛋 TFT。
    public static func supportsMz3SpeedToggle(_ firmware: String) -> Bool {
        isMz3Profile(firmware)
    }

    public static func operationProfileLabel(_ firmware: String) -> String {
        if isVzMixProfile(firmware) { return "VZ MIX DIS v3.2.7" }
        if isMz1Profile(firmware) { return "MZ1 30 DIS v2.0.4" }
        if isF90mProfile(firmware) { return "F90M / 老款 FZMix DIS V2.5.11" }
        if isNzMixProfile(firmware) { return "NZMIX DIS V1.3.14" }
        if isFz3Profile(firmware) { return "Fz3 110 DIS v14.1.11" }
        if isMmax2Profile(firmware) { return "Mmax2 110P v6.4.1" }
        if isMmax110Mk2Profile(firmware) { return "MMax110MK2" }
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
        if isVzMixProfile(firmware) { return vzMixStockAsset }
        if isMz1Profile(firmware) { return mz1StockAsset }
        if isF90mProfile(firmware) { return f90mStockAsset }
        if isMmax110Mk2Profile(firmware) { return mmax110Mk2StockAsset }
        if isNzMixProfile(firmware) { return nzMixStockAsset }
        if isFz3Profile(firmware) { return fz3StockAsset }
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
        if isVzMixProfile(firmware) { return vzMixStockSha256 }
        if isMz1Profile(firmware) { return mz1StockSha256 }
        if isF90mProfile(firmware) { return f90mStockSha256 }
        if isMmax110Mk2Profile(firmware) { return mmax110Mk2StockSha256 }
        if isNzMixProfile(firmware) { return nzMixStockSha256 }
        if isFz3Profile(firmware) { return fz3StockSha256 }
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
        if isVzMixProfile(firmware) { return vzMixSpeedAsset }
        if isMz1Profile(firmware) { return mz1SpeedAsset }
        if isF90mProfile(firmware) { return f90mSpeedAsset }
        if isNzMixProfile(firmware) { return nzMixDisplayAsset }
        if isFz3Profile(firmware) { return fz3SpeedAsset }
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
        if isVzMixProfile(firmware) { return vzMixSpeedSha256 }
        if isMz1Profile(firmware) { return mz1SpeedSha256 }
        if isF90mProfile(firmware) { return f90mSpeedSha256 }
        if isNzMixProfile(firmware) { return nzMixDisplaySha256 }
        if isFz3Profile(firmware) { return fz3SpeedSha256 }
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
        if isVzMixProfile(firmware) { return vzMixEncryptedSize }
        if isMz1Profile(firmware) { return mz1EncryptedSize }
        if isMmax110Mk2Profile(firmware) { return mmax110Mk2EncryptedSize }
        if isF90mProfile(firmware) { return f90mEncryptedSize }
        if isNzMixProfile(firmware) { return nzMixEncryptedSize }
        if isFz3Profile(firmware) { return fz3EncryptedSize }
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

    /// NZMIX 第三方「加速紫色爆闪解25」固件，与解速包尺寸一致。
    public static func nzMixBoostAsset(for firmware: String) -> String? {
        isNzMixProfile(firmware) ? nzMixBoostAsset : nil
    }

    public static func nzMixBoostSha256(for firmware: String) -> String? {
        isNzMixProfile(firmware) ? nzMixBoostSha256 : nil
    }

    // MARK: - TFT assets

    public static func tftAsset(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) || isFz330Profile(firmware) || isFz3Profile(firmware) {
            return mz3TftStockAsset
        }
        if isMz3Profile(firmware) { return mz3TftStockAsset }
        if isF2z110Profile(firmware) { return f2z110TftAsset }
        if isMzMixProfile(firmware) { return tftStockAsset }
        return nil
    }

    public static func tftSha256(for firmware: String) -> String? {
        if isMzMax2025Profile(firmware) || isFz330Profile(firmware) || isFz3Profile(firmware) {
            return mz3TftStockSha256
        }
        if isMz3Profile(firmware) { return mz3TftStockSha256 }
        if isF2z110Profile(firmware) { return f2z110TftSha256 }
        if isMzMixProfile(firmware) { return tftStockSha256 }
        return nil
    }

    public static func tftEncryptedSize(for firmware: String) -> Int? {
        if isMzMax2025Profile(firmware) || isFz330Profile(firmware) || isFz3Profile(firmware) {
            return mz3TftStockEncryptedSize
        }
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

    // MARK: - Serial based auto selection (Android: selectFirmwareForVehicle)

    public static func profile(forSerial serial: String?) -> String? {
        guard let serial, serial.count >= 4 else { return nil }
        let code = String(serial.prefix(4)).uppercased()
        // Fz110 与 F90M 共用 DIS v2.5.11 及其 128 B 锁定 OTA 方案。
        if code == "N9DF" || VehicleModelCatalog.isF90mSerial(serial) { return f90m }
        switch code {
        case "0WDA": return mzMixV1
        case "4LDA", "4LDB": return mz3_30
        case "2PDE": return mzMix25
        case "2PDD": return mz110_25
        case "2VDA": return mmax110Mk2
        case "1RDA", "1RDF": return mmax2_110P
        case "0KDK": return f2z110Max
        case "36DC": return fz330
        case "36DB": return fz3_110
        case "0MDA": return cz90
        case "N9DP": return f90m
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
            case mzMixTftMenuSha256: return "MZMIX2024 TFT 菜单固件 v19.4"
            default: return nil
            }
        }
        switch value {
        case disStockSha256: return "DIS 原厂 v601"
        case disSpeedSha256: return "DIS 速度解锁固件"
        case lightingFirmwareSha256: return "MZMIX2024 DIS v14 TFT R4"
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
        case fz3StockSha256: return "Fz3 110 DIS v14.1.11 原厂"
        case fz3SpeedSha256: return "Fz3 110 DIS v14.1.11 解速"
        case nzMixStockSha256: return "NZMIX DIS V1.3.14 原厂"
        case nzMixDisplaySha256: return "NZMIX DIS V1.3.14 第三方显示固件"
        case nzMixBoostSha256: return "NZMIX DIS \(nzMixBoostLabel)（第三方用户上传）"
        case f90mStockSha256: return "F90M / Fz110 / 老款 FZMix DIS V2.5.11 原厂"
        case f90mSpeedSha256: return "F90M / Fz110 / 老款 FZMix DIS V2.5.11 解速"
        case vzMixStockSha256: return "VZ MIX DIS v3.2.7 原厂（第三方用户上传）"
        case vzMixSpeedSha256: return "VZ MIX DIS v3.2.7 解速（第三方用户上传）"
        case mz1StockSha256: return "MZ1 30 DIS v2.0.4 原厂（第三方用户上传）"
        case mz1SpeedSha256: return "MZ1 30 DIS v2.0.4 解速 + KW（第三方用户上传）"
        case mmax110Mk2StockSha256: return "MMax110MK2 DIS 原厂"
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
