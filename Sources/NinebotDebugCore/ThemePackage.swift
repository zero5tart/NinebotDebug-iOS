import Foundation

public enum ThemePackageError: LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

/// `NTM1` external theme container for the TFT cluster's `/data/mios` slots.
///
/// 128-byte header (`magic "NTM1"`, ABI 1, 854x480 canvas, payload/header
/// CRC32, 20-byte slug, 32-byte title) followed by the theme blob.
public struct ThemePackage {
    public let data: [UInt8]
    public let slug: String
    public let title: String
    public let flags: UInt32
    public let canvasWidth: Int
    public let canvasHeight: Int
    /// CRC32 over the whole file, used as the slot identity on the cluster.
    public let fullCRC32: UInt32

    public var totalBytes: Int { data.count }
    /// The cluster expects the slug trimmed to 20 bytes in the BEGIN payload.
    public var slugBytes20: [UInt8] {
        var out = Array(slug.utf8.prefix(19))
        while out.count < 20 { out.append(0) }
        return out
    }

    /// v1.6.5 migrates the cluster to a 1 MB ceiling (previously 384 KB).
    public static let maxBytes = MthProtocol.maxThemeBytes
    public static let headerSize = 128
    public static let magic: UInt32 = 0x314D_544E // "NTM1" little endian
    public static let abiVersion = 1
    public static let canvasWidth = 854
    public static let canvasHeight = 480

    public static func validate(_ data: [UInt8]) throws -> ThemePackage {
        guard data.count >= headerSize else {
            throw ThemePackageError.invalid("文件过小，不是有效 .ntm 主题包")
        }
        guard data.count <= maxBytes else {
            throw ThemePackageError.invalid("主题包超过 1 MB 上限")
        }
        let magicValue = readU32LE(data, 0)
        let headerSize = Int(readU16LE(data, 4))
        let abi = Int(readU16LE(data, 6))
        let totalBytes = Int(readU32LE(data, 8))
        let payloadCRC = readU32LE(data, 12)
        let headerCRC = readU32LE(data, 16)
        let width = Int(readU16LE(data, 20))
        let height = Int(readU16LE(data, 22))
        let flags = readU32LE(data, 24)

        guard magicValue == magic else {
            throw ThemePackageError.invalid("魔数不匹配（非 NTM1 主题包）")
        }
        guard headerSize == ThemePackage.headerSize, abi == abiVersion else {
            throw ThemePackageError.invalid("不支持的 NTM 版本：abi=\(abi)")
        }
        guard totalBytes == data.count else {
            throw ThemePackageError.invalid("文件长度不匹配（\(data.count) vs \(totalBytes)）")
        }
        guard width == canvasWidth, height == canvasHeight else {
            throw ThemePackageError.invalid("分辨率不匹配（\(width)x\(height)，需要 854x480）")
        }
        var headerBytes = Array(data[0..<headerSize])
        headerBytes[16] = 0
        headerBytes[17] = 0
        headerBytes[18] = 0
        headerBytes[19] = 0
        guard CRC32.checksum(headerBytes) == headerCRC else {
            throw ThemePackageError.invalid("主题包头 CRC32 校验失败")
        }
        guard CRC32.checksum(data, offset: headerSize, count: data.count - headerSize) == payloadCRC else {
            throw ThemePackageError.invalid("主题包数据载荷 CRC32 校验失败")
        }
        guard let slug = readCString(Array(data[28..<48])) else {
            throw ThemePackageError.invalid("主题 slug 缺失 NUL 结束符或为空")
        }
        let title = readCString(Array(data[48..<80])) ?? slug
        return ThemePackage(
            data: data,
            slug: slug,
            title: title.isEmpty ? slug : title,
            flags: flags,
            canvasWidth: width,
            canvasHeight: height,
            fullCRC32: CRC32.checksum(data)
        )
    }

    private static func readCString(_ bytes: [UInt8]) -> String? {
        guard let end = bytes.firstIndex(of: 0) else { return nil }
        let text = String(decoding: bytes[0..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    private static func readU16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readU32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
