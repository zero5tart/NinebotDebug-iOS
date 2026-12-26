import Foundation

/// F2Z 110 Max DIS 2401 灯效固件包生成器（对应上游 `F2ZFirmwareGenerator`）。
///
/// 底包固定为版本六明文镜像，只改写两路灯效配置字与容器 CRC，再按原厂 TEA 容器加密。
public enum F2ZFirmwareGenerator {
    public static let baseSize = 430_156
    public static let baseSha256 = "eee3fe2abb4b8f6d9bfd48ee614c2651f0749c97040eb074fe95f327917fedaa"
    public static let defaultEncryptedSha256 = "7dd254148e523a4a1795a79ba817fe2a7533627b0e0bbdc8fe37dc55e078198f"
    public static let baseAsset = "F2Z_110MAX_DIS_2401_lighting_base.bin"

    private static let configMagicOffset = 0x67BE0
    private static let declaredImageSize = 0x68C48
    private static let containerHeaderSize = 0x400
    private static let containerCrcOffset = 0x10
    private static let configMagic: UInt32 = 0x4C47_5636
    private static let offsets = [
        0x67BE4, // fixed_enabled
        0x67BE8, // threshold_w
        0x67BEC, // min_speed_raw
        0x67BF0, // enter_delay_ms
        0x67BF4, // exit_delay_ms
        0x67BF8, // peak_enabled
        0x67BFC, // peak_threshold
        0x67C00, // power_packed
        0x67C04, // power_color2
        0x67C08, // power_shift
        0x67C0C, // parking_packed
        0x67C10, // parking_color2
        0x67C14, // parking_shift
        0x67C18, // running_packed
        0x67C1C, // running_color2
        0x67C20, // running_shift
        0x67C24, // display_enabled
        0x67C28, // nitro_source
        0x67C2C, // trigger_mode
        0x67C30  // throttle_percent
    ]
    private static let magic = Array("RAW D3X2FCT\0".utf8)
    private static let codeSignature: [UInt8] = [0x2d, 0xe9, 0xff, 0x50, 0x83, 0xb0, 0x00, 0x20]

    private static let powerColor1: UInt32 = 0xFF69B4
    private static let powerColor2: UInt32 = 0x00D7FF
    private static let parkingColor2: UInt32 = 0x00D7FF
    private static let runningColor2: UInt32 = 0xFF4FD8
    private static let frequencyHz = 4

    public enum Failure: Error, LocalizedError {
        case invalidBaseSize
        case baseChecksumMismatch
        case containerMismatch
        case codeSignatureMismatch
        case configMagicMismatch
        case imageLengthMismatch
        case unexpectedPatch(Int)
        case invalidMode(String)
        case invalidShift(String)
        case invalidColor(String)
        case encryptedSizeMismatch(Int)

        public var errorDescription: String? {
            switch self {
            case .invalidBaseSize: return "内置底包大小不正确"
            case .baseChecksumMismatch: return "内置底包校验失败，已停止生成"
            case .containerMismatch: return "底包车型容器不匹配"
            case .codeSignatureMismatch: return "版本六附加代码入口特征不匹配"
            case .configMagicMismatch: return "版本六参数区标识不匹配"
            case .imageLengthMismatch: return "底包镜像长度不匹配"
            case .unexpectedPatch(let offset): return "检测到预期之外的固件修改：0x" + String(offset, radix: 16)
            case .invalidMode(let label): return "\(label)灯效仅支持常亮或呼吸"
            case .invalidShift(let label): return "\(label)呼吸周期无效"
            case .invalidColor(let label): return "\(label)颜色格式无效"
            case .encryptedSizeMismatch(let size): return "固件包大小异常：\(size)"
            }
        }
    }

    /// 灯效参数。模式：0 常亮 / 2 呼吸；周期档位 1…5 约 0.5/1/2/4/8 秒。
    public struct Config: Equatable {
        public var parkingMode: Int
        public var parkingShift: Int
        public var parkingColor: UInt32
        public var runningEnabled: Bool
        public var runningMode: Int
        public var runningShift: Int
        public var runningColor: UInt32
        public var displayEnabled: Bool

        public init(parkingMode: Int = 2,
                    parkingShift: Int = 3,
                    parkingColor: UInt32 = 0xFF69B4,
                    runningEnabled: Bool = true,
                    runningMode: Int = 2,
                    runningShift: Int = 3,
                    runningColor: UInt32 = 0x87CEFA,
                    displayEnabled: Bool = true) {
            self.parkingMode = parkingMode
            self.parkingShift = parkingShift
            self.parkingColor = parkingColor
            self.runningEnabled = runningEnabled
            self.runningMode = runningMode
            self.runningShift = runningShift
            self.runningColor = runningColor
            self.displayEnabled = displayEnabled
        }
    }

    public struct Result: Equatable {
        public let bytes: [UInt8]
        public let sha256: String
        public let fileName: String
        public let summary: String
    }

    public static func generate(base: [UInt8], config: Config) throws -> Result {
        guard base.count == baseSize else { throw Failure.invalidBaseSize }
        guard sha256Hex(base) == baseSha256 else { throw Failure.baseChecksumMismatch }

        let derived = try deriveConfig(config)

        guard Array(base[0..<magic.count]) == magic else { throw Failure.containerMismatch }
        guard Array(base[0x67594..<0x6759C]) == codeSignature else { throw Failure.codeSignatureMismatch }
        guard read32(base, configMagicOffset) == configMagic else { throw Failure.configMagicMismatch }
        let declared = Int(read32(base, 0x0C))
        guard declared == declaredImageSize, containerHeaderSize + declared + 4 == base.count else {
            throw Failure.imageLengthMismatch
        }

        var plain = base
        for (index, offset) in offsets.enumerated() {
            write32(&plain, offset, derived[index])
        }
        let crc = CRC32.checksum(plain,
                                 offset: containerHeaderSize,
                                 count: declaredImageSize)
        write32(&plain, containerCrcOffset, crc)

        var allowed = [Bool](repeating: false, count: plain.count)
        for i in 0..<4 { allowed[containerCrcOffset + i] = true }
        for offset in offsets {
            for i in 0..<4 { allowed[offset + i] = true }
        }
        for i in 0..<plain.count where plain[i] != base[i] && !allowed[i] {
            throw Failure.unexpectedPatch(i)
        }

        let encrypted = NinebotTea().encrypt(plain)
        guard encrypted.count == baseSize + 4 else {
            throw Failure.encryptedSizeMismatch(encrypted.count)
        }
        return Result(bytes: encrypted,
                      sha256: sha256Hex(encrypted),
                      fileName: fileName(config),
                      summary: summary(config))
    }

    public static func fileName(_ config: Config) -> String {
        let running = config.runningEnabled ? modeName(config.runningMode) : "已关闭"
        return "F2Z110MAX_DIS2401_P档" + modeName(config.parkingMode)
            + "_行车" + running + "_单色_版本六.bin"
    }

    public static func summary(_ config: Config) -> String {
        "P 档 " + modeName(config.parkingMode)
            + " · 行车 " + (config.runningEnabled ? modeName(config.runningMode) : "已关闭")
    }

    public static func modeName(_ mode: Int) -> String {
        switch mode {
        case 0: return "常亮"
        case 2: return "呼吸"
        default: return "未知"
        }
    }

    public static func sha256Hex(_ data: [UInt8]) -> String {
        SHA256Digest.hex(data)
    }

    // MARK: - Internals

    private static func deriveConfig(_ config: Config) throws -> [UInt32] {
        try validate(config, mode: config.parkingMode, shift: config.parkingShift,
                     color: config.parkingColor, label: "P 档")
        try validate(config, mode: config.runningMode, shift: config.runningShift,
                     color: config.runningColor, label: "行车灯")

        var values = [UInt32](repeating: 0, count: offsets.count)
        values[0] = 1                    // fixed_enabled
        values[1] = 10_000               // threshold_w (10 kW)
        values[2] = 3_000                // min_speed_raw (3 km/h)
        values[3] = 100                  // enter_delay_ms
        values[4] = 250                  // exit_delay_ms
        values[5] = 0                    // peak_enabled
        values[6] = 50                   // peak_threshold
        values[7] = packedWord(mode: 1, hz: frequencyHz, color: powerColor1)
        values[8] = powerColor2
        values[9] = 3                    // power_shift
        values[10] = packedWord(mode: config.parkingMode, hz: frequencyHz, color: config.parkingColor)
        values[11] = parkingColor2
        values[12] = UInt32(config.parkingShift)
        values[13] = config.runningEnabled
            ? packedWord(mode: config.runningMode, hz: frequencyHz, color: config.runningColor) : 0
        values[14] = config.runningEnabled ? runningColor2 : 0
        values[15] = config.runningEnabled ? UInt32(config.runningShift) : 0
        values[16] = config.displayEnabled ? 1 : 0
        values[17] = 1                   // nitro_source
        values[18] = 0                   // trigger_mode
        values[19] = 60                  // throttle_percent
        return values
    }

    private static func validate(_ config: Config, mode: Int, shift: Int,
                                 color: UInt32, label: String) throws {
        guard mode == 0 || mode == 2 else { throw Failure.invalidMode(label) }
        guard (1...5).contains(shift) else { throw Failure.invalidShift(label) }
        guard color <= 0xFF_FFFF else { throw Failure.invalidColor(label) }
    }

    private static func packedWord(mode: Int, hz: Int, color: UInt32) -> UInt32 {
        let packedMode = UInt32(mode | ((hz - 1) << 3)) & 0xFF
        return ((packedMode << 24) | (color & 0xFF_FFFF))
    }

    private static func read32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func write32(_ data: inout [UInt8], _ offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value & 0xFF)
        data[offset + 1] = UInt8((value >> 8) & 0xFF)
        data[offset + 2] = UInt8((value >> 16) & 0xFF)
        data[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
}
