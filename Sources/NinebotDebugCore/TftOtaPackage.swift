import Foundation

public enum TftOtaError: LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

/// `D2X5` OTA container used by the TFT 2.5.15 (BES2003) instrument cluster.
///
/// Layout: 128-byte plain-text `D2X5` header followed by a ZIP archive holding
/// exactly four partitions (`nuttx_ota.bin`, `nuttx_ap.bin`, `nuttx_a7.bin`,
/// `nuttx_a7_psram_xip.bin`) and their raw 16-byte `.md5` digests.
///
/// Every gate from `WifiTftOtaClient.validateTftOtaPackage` is reproduced so a
/// malformed or wrong-version package is rejected locally before any byte is
/// pushed to the cluster.
public struct TftOtaPackage {
    public struct Partition {
        public let name: String
        public let bytes: [UInt8]
        public let md5: [UInt8]
    }

    public let data: [UInt8]
    public let firmwareVersion: UInt32
    public let partitions: [Partition]

    public var totalBytes: Int { data.count }
    public var md5: [UInt8] { MD5.hash(data) }
    public var iapCRC: Int { NinebotFrames.iapCRC(data) }

    public static let maxBytes = 7_340_032
    public static let headerSize = 128
    /// 2.5.15 encoded as `0x0002050F`.
    public static let expectedFirmwareVersion: UInt32 = 0x0002_050F

    private static let d2x5Magic: [UInt8] = [0x44, 0x32, 0x58, 0x35]
    private static let d2x5Fixed: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
    private static let zipMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    /// BES195x image footer magic (`0xBE57341D` little endian in the payload).
    private static let besFooter: [UInt8] = [0x1D, 0x34, 0x57, 0xBE]
    private static let otaHeader: [UInt8] = [0x1C, 0xEC, 0x57, 0xBE]
    private static let partitionLimits: [(String, Int)] = [
        ("nuttx_ota.bin", 524_288),
        ("nuttx_ap.bin", 2_621_440),
        ("nuttx_a7.bin", 262_144),
        ("nuttx_a7_psram_xip.bin", 4_718_592)
    ]
    private static let minimumXipBytes = 4_460_548
    private static let romfsOffset = 3_429_580
    private static let romfsMagic: [UInt8] = Array("-rom1fs-".utf8)
    private static let xipBaseAddress: Int = 873_463_808
    private static let mmuRxEndOffset = 1_393_436
    private static let mmuRxMinimum: Int = 877_924_352
    private static let psramHeapStartOffset = 87_200
    private static let psramHeapLimit: Int = 879_755_264

    public static func validate(_ data: [UInt8]) throws -> TftOtaPackage {
        guard data.count >= 256 else {
            throw TftOtaError.invalid("固件文件过小")
        }
        guard data.count <= maxBytes else {
            throw TftOtaError.invalid("固件超过 AP 7.0 MiB 上限（\(data.count) B）")
        }
        guard Array(data[0..<4]) == d2x5Magic else {
            throw TftOtaError.invalid("拒绝刷入非 D2X5 格式固件（缺少 D2X5 128 字节头部）")
        }
        guard Array(data[4..<12]) == d2x5Fixed else {
            throw TftOtaError.invalid("拒绝刷入加密或损坏的 D2X5 头（必须是明文 D2X5 头）")
        }
        let headerLength = readUInt32BE(data, 16)
        let firmwareVersion = readUInt32BE(data, 20)
        guard headerLength == UInt32(headerSize), data.count > 132,
              Array(data[128..<132]) == zipMagic else {
            throw TftOtaError.invalid("D2X5 128 字节头之后不是有效的 ZIP 归档")
        }
        guard firmwareVersion == expectedFirmwareVersion else {
            throw TftOtaError.invalid(String(
                format: "拒绝刷入非 2.5.15 固件头（D2X5 fwVer=0x%08X != 0x0002050F）",
                firmwareVersion
            ))
        }

        // 目录白名单：只允许四个分区与各自的 16 字节摘要。
        var allowed: [String: Int] = [:]
        for (name, limit) in partitionLimits {
            allowed[name] = limit
            allowed[name + ".md5"] = 16
        }
        let zip = try ZipArchive(data: data, baseOffset: headerSize)
        var contents: [String: [UInt8]] = [:]
        for entry in zip.entries {
            guard let limit = allowed[entry.name] else {
                throw TftOtaError.invalid("固件包包含额外文件：\(entry.name)")
            }
            guard contents[entry.name] == nil else {
                throw TftOtaError.invalid("固件包包含重复文件：\(entry.name)")
            }
            let bytes = try zip.extract(entry)
            guard bytes.count <= limit else {
                throw TftOtaError.invalid("分区大小越界：\(entry.name)")
            }
            contents[entry.name] = bytes
        }

        var partitions: [Partition] = []
        for (name, limit) in partitionLimits {
            guard let binary = contents[name], let digest = contents[name + ".md5"] else {
                throw TftOtaError.invalid("拒绝刷入不完整包：BES2003 A/B 切槽必须包含完整 4 分区及 .md5，缺少 \(name)")
            }
            guard binary.count >= 1024, binary.count <= limit else {
                throw TftOtaError.invalid("\(name) 大小越界（\(binary.count) B，Flash 分区上限 \(limit) B）")
            }
            guard digest.count == 16 else {
                throw TftOtaError.invalid("\(name).md5 必须是 16 字节原始二进制摘要")
            }
            guard MD5.hash(binary) == digest else {
                throw TftOtaError.invalid("\(name) 内部 MD5 校验不匹配，固件包已损坏！")
            }
            partitions.append(Partition(name: name, bytes: binary, md5: digest))
        }

        guard let ota = contents["nuttx_ota.bin"], let ap = contents["nuttx_ap.bin"],
              let a7 = contents["nuttx_a7.bin"], let xip = contents["nuttx_a7_psram_xip.bin"] else {
            throw TftOtaError.invalid("固件包缺少 BES2003 分区")
        }

        guard ota.count >= 4, Array(ota[0..<4]) == otaHeader, hasBesFooter(ota) else {
            throw TftOtaError.invalid("nuttx_ota.bin 启动头或 BES 尾部魔数无效")
        }
        guard hasBesFooter(ap) else {
            throw TftOtaError.invalid("nuttx_ap.bin BES 尾部魔数 (0xBE57341D) 无效")
        }
        let a7Header = Int(readUInt32BE(a7, 0))
        guard a7Header + 4 == a7.count, a7Header % 4 == 0 else {
            throw TftOtaError.invalid("nuttx_a7.bin 长度头或 4 字节对齐无效（\(a7Header)+4 != \(a7.count)）")
        }
        guard xip.count >= minimumXipBytes else {
            throw TftOtaError.invalid("A7 XIP 镜像不完整")
        }
        let xipHeader = Int(readUInt32BE(xip, 0))
        guard xipHeader + 4 == xip.count, xipHeader % 4 == 0 else {
            throw TftOtaError.invalid("nuttx_a7_psram_xip.bin 长度头或 GPDMA 4 字节对齐无效（\(xipHeader)+4 != \(xip.count)）")
        }
        let imageEnd = xipBaseAddress + xipHeader
        let mmuRxEnd = Int(readInt32LE(xip, mmuRxEndOffset))
        guard mmuRxEnd % 4096 == 0, mmuRxEnd >= mmuRxMinimum, mmuRxEnd <= imageEnd else {
            throw TftOtaError.invalid(String(
                format: "拒绝刷入：A7 MMU RX 边界异常（0x%08X，未按 4KB 对齐或超出镜像末尾 0x%08X）",
                mmuRxEnd, imageEnd
            ))
        }
        let psramHeapStart = Int(readInt32LE(xip, psramHeapStartOffset))
        guard psramHeapStart >= imageEnd, psramHeapStart < psramHeapLimit else {
            throw TftOtaError.invalid(String(
                format: "拒绝刷入：A7 PSRAM 堆起点（0x%08X）与代码/BSS 区间（< 0x%08X）冲突！",
                psramHeapStart, imageEnd
            ))
        }
        guard xip.count >= romfsOffset + 8,
              Array(xip[romfsOffset..<(romfsOffset + 8)]) == romfsMagic else {
            throw TftOtaError.invalid("拒绝刷入：A7 内置 NSHInitVol (/etc) ROMFS 头部魔数损坏！")
        }
        var romfsSum: UInt32 = 0
        var cursor = romfsOffset
        while cursor < romfsOffset + 512 {
            romfsSum = romfsSum &+ readUInt32BE(xip, cursor)
            cursor += 4
        }
        guard romfsSum == 0 else {
            throw TftOtaError.invalid(String(
                format: "拒绝刷入：A7 内置 NSHInitVol (/etc 字库/启动脚本) ROMFS 校验和损坏（0x%08X != 0）",
                romfsSum
            ))
        }

        return TftOtaPackage(data: data, firmwareVersion: firmwareVersion, partitions: partitions)
    }

    private static func hasBesFooter(_ image: [UInt8]) -> Bool {
        guard image.count >= 16 else { return false }
        return Array(image[(image.count - 8)..<(image.count - 4)]) == besFooter
    }

    private static func readUInt32BE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func readInt32LE(_ bytes: [UInt8], _ offset: Int) -> Int32 {
        guard offset + 4 <= bytes.count else { return 0 }
        let value = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        return Int32(bitPattern: value)
    }
}

/// Minimal ZIP central-directory reader. Local-header offsets are relative to
/// the archive start, which sits right after the 128-byte D2X5 header.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
    }

    private let bytes: [UInt8]
    private let baseOffset: Int
    let entries: [Entry]

    init(data: [UInt8], baseOffset: Int) throws {
        self.bytes = data
        self.baseOffset = baseOffset
        let archiveStart = baseOffset
        let archiveEnd = data.count
        var eocd = -1
        let lowerBound = max(archiveStart, archiveEnd - 65_557)
        var probe = archiveEnd - 22
        while probe >= lowerBound {
            if data[probe] == 0x50, data[probe + 1] == 0x4B, data[probe + 2] == 0x05, data[probe + 3] == 0x06 {
                eocd = probe
                break
            }
            probe -= 1
        }
        guard eocd >= 0, eocd + 22 <= archiveEnd else {
            throw TftOtaError.invalid("ZIP 归档缺少中央目录结尾记录")
        }
        let entryCount = Int(Self.readU16(data, eocd + 10))
        let directorySize = Int(Self.readU32(data, eocd + 12))
        let directoryOffset = Int(Self.readU32(data, eocd + 16))
        let directoryStart = archiveStart + directoryOffset
        guard entryCount >= 0, directoryStart + directorySize <= archiveEnd else {
            throw TftOtaError.invalid("ZIP 中央目录越界")
        }

        var parsed: [Entry] = []
        var cursor = directoryStart
        for _ in 0..<entryCount {
            guard cursor + 46 <= archiveEnd,
                  Self.readU32(data, cursor) == 0x0201_4B50 else {
                throw TftOtaError.invalid("ZIP 中央目录项损坏")
            }
            let method = Self.readU16(data, cursor + 10)
            let crc = Self.readU32(data, cursor + 16)
            let compressed = Int(Self.readU32(data, cursor + 20))
            let uncompressed = Int(Self.readU32(data, cursor + 24))
            let nameLength = Int(Self.readU16(data, cursor + 28))
            let extraLength = Int(Self.readU16(data, cursor + 30))
            let commentLength = Int(Self.readU16(data, cursor + 32))
            let localOffset = Int(Self.readU32(data, cursor + 42))
            guard cursor + 46 + nameLength <= archiveEnd else {
                throw TftOtaError.invalid("ZIP 中央目录文件名越界")
            }
            let nameBytes = Array(data[(cursor + 46)..<(cursor + 46 + nameLength)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            parsed.append(Entry(
                name: name,
                method: method,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localOffset: localOffset
            ))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        entries = parsed
    }

    func extract(_ entry: Entry) throws -> [UInt8] {
        let local = baseOffset + entry.localOffset
        guard local + 30 <= bytes.count, Self.readU32(bytes, local) == 0x0403_4B50 else {
            throw TftOtaError.invalid("ZIP 局部文件头损坏：\(entry.name)")
        }
        let nameLength = Int(Self.readU16(bytes, local + 26))
        let extraLength = Int(Self.readU16(bytes, local + 28))
        let dataStart = local + 30 + nameLength + extraLength
        guard dataStart + entry.compressedSize <= bytes.count else {
            throw TftOtaError.invalid("ZIP 条目数据越界：\(entry.name)")
        }
        let raw = Array(bytes[dataStart..<(dataStart + entry.compressedSize)])
        let payload: [UInt8]
        switch entry.method {
        case 0:
            payload = raw
        case 8:
            payload = try Self.inflate(raw)
        default:
            throw TftOtaError.invalid("不支持的 ZIP 压缩方式 \(entry.method)：\(entry.name)")
        }
        guard payload.count == entry.uncompressedSize else {
            throw TftOtaError.invalid("ZIP 条目解压长度不符：\(entry.name)")
        }
        guard CRC32.checksum(payload) == entry.crc32 else {
            throw TftOtaError.invalid("ZIP 条目 CRC32 校验失败：\(entry.name)")
        }
        return payload
    }

    private static func inflate(_ data: [UInt8]) throws -> [UInt8] {
        #if canImport(Compression)
        let source = NSData(bytes: data, length: data.count)
        do {
            let result = try source.decompressed(using: .zlib)
            return [UInt8](result)
        } catch {
            throw TftOtaError.invalid("ZIP 条目解压失败：\(error.localizedDescription)")
        }
        #else
        throw TftOtaError.invalid("当前平台缺少解压支持，无法校验固件包")
        #endif
    }

    private static func readU16(_ data: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readU32(_ data: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
