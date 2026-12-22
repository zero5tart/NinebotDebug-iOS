import Foundation

/// MTH1 request/response protocol of the TFT theme service (TCP/UDP 16869),
/// reverse engineered from `com.mios.flasher.ThemeUploadClient`.
///
/// Packet: `"MTH1" | ver=1 | op | slot | status | reqId | offset | length |
/// crc32 | payload` (all integers little endian). TCP prefixes every packet
/// with its 32-bit length; UDP sends the bare packet, and replies echo the
/// request opcode with bit 7 set plus the same reqId.
public enum MthProtocol {
    public static let port = 16869
    public static let otaPort = 16868
    public static let magic: UInt32 = 0x3148_544D // "MTH1" little endian
    public static let version: UInt8 = 1
    public static let headerSize = 24
    public static let chunkBytes = 384
    public static let maxSlots = 8
    public static let builtinSlot = 255
    public static let maxThemeBytes = 393_216

    public static let opHello: UInt8 = 1
    public static let opList: UInt8 = 2
    public static let opBegin: UInt8 = 16
    public static let opData: UInt8 = 17
    public static let opCommit: UInt8 = 18
    public static let opAbort: UInt8 = 19
    public static let opSelect: UInt8 = 32
    public static let opDelete: UInt8 = 33

    public struct Response {
        public let op: UInt8
        public let slot: UInt8
        public let status: UInt8
        public let reqId: UInt32
        /// For DATA this is the next expected offset (resume point); for LIST it
        /// carries the directory length; for COMMIT the active slot.
        public let offset: Int32
        public let length: Int32
        public let crc32: UInt32
        public let payload: [UInt8]

        public var isSuccess: Bool { status == 0 }
    }

    public struct Slot {
        public let slot: Int
        public let used: Bool
        public let flags: UInt8
        public let size: Int
        public let crc32: UInt32
        public let slug: String
        public let title: String
    }

    public struct Catalog {
        public let activeSlot: Int
        public let activeState: Int32
        public let sequence: UInt32
        public let slots: [Slot]
    }

    public static func packet(
        op: UInt8,
        slot: UInt8 = 0,
        reqId: UInt32,
        offset: Int32 = 0,
        length: Int32 = 0,
        crc32: UInt32 = 0,
        payload: [UInt8] = []
    ) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(headerSize + payload.count)
        out.append(contentsOf: littleEndian32(magic))
        out.append(version)
        out.append(op)
        out.append(slot)
        out.append(0)
        out.append(contentsOf: littleEndian32(reqId))
        out.append(contentsOf: littleEndian32(UInt32(bitPattern: offset)))
        out.append(contentsOf: littleEndian32(UInt32(bitPattern: length)))
        out.append(contentsOf: littleEndian32(crc32))
        out.append(contentsOf: payload)
        return out
    }

    /// TCP framing: 32-bit little-endian length prefix.
    public static func lengthPrefix(_ packet: [UInt8]) -> [UInt8] {
        littleEndian32(UInt32(packet.count)) + packet
    }

    public static func parse(
        _ bytes: [UInt8],
        expecting op: UInt8,
        reqId: UInt32
    ) throws -> Response {
        guard bytes.count >= headerSize else {
            throw ThemePackageError.invalid("响应长度不足（\(bytes.count) B）")
        }
        let magicValue = readU32LE(bytes, 0)
        let versionValue = bytes[4]
        let responseOp = bytes[5]
        let status = bytes[7]
        let responseReqId = readU32LE(bytes, 8)
        guard magicValue == magic, versionValue == version else {
            throw ThemePackageError.invalid("响应包头校验不匹配（op=0x\(String(format: "%02X", responseOp))）")
        }
        guard responseOp == (op | 0x80) else {
            throw ThemePackageError.invalid("响应操作码不匹配（0x\(String(format: "%02X", responseOp)) != 0x\(String(format: "%02X", op | 0x80))）")
        }
        guard responseReqId == reqId else {
            throw ThemePackageError.invalid("响应序号不匹配（\(responseReqId) != \(reqId)）")
        }
        let response = Response(
            op: responseOp,
            slot: bytes[6],
            status: status,
            reqId: responseReqId,
            offset: readI32LE(bytes, 12),
            length: readI32LE(bytes, 16),
            crc32: readU32LE(bytes, 20),
            payload: bytes.count > headerSize ? Array(bytes[headerSize...]) : []
        )
        guard status == 0 else {
            throw ThemePackageError.invalid(errorText(status))
        }
        return response
    }

    /// HELLO reply: `offset` carries the cluster's max theme bytes, `length`
    /// carries the NTM ABI version.
    public static func parseHello(_ response: Response) throws -> (maxThemeBytes: Int, abi: Int) {
        let maxBytes = Int(response.offset)
        let abi = Int(response.length)
        guard abi == 1 else {
            throw ThemePackageError.invalid("车机 NTM ABI 版本不匹配：\(abi)")
        }
        return (maxBytes, abi)
    }

    /// LIST reply: `slot` = active slot, `offset` = active state, `length` =
    /// directory length, `crc32` = catalog sequence, payload = 8 x 64-byte slots.
    public static func parseCatalog(_ response: Response) throws -> Catalog {
        let body = response.payload
        let activeSlot = Int(response.slot)
        let activeState = response.offset
        let directoryLength = Int(response.length)
        let sequence = response.crc32
        guard directoryLength >= 512, body.count >= 512 else {
            throw ThemePackageError.invalid("车机目录返回长度异常（\(body.count + headerSize) B）")
        }
        var slots: [Slot] = []
        for index in 0..<maxSlots {
            let base = index * 64
            let used = body[base] != 0
            let flags = body[base + 1]
            let size = Int(readI32LE(body, base + 4))
            let crc = readU32LE(body, base + 8)
            let slug = readBoundedCString(Array(body[(base + 12)..<(base + 32)]))
            let title = readBoundedCString(Array(body[(base + 32)..<(base + 64)]))
            slots.append(Slot(
                slot: index,
                used: used,
                flags: flags,
                size: size,
                crc32: crc,
                slug: slug,
                title: title.isEmpty ? "slot_\(index)" : title
            ))
        }
        return Catalog(
            activeSlot: activeSlot,
            activeState: activeState,
            sequence: sequence,
            slots: slots
        )
    }

    public static func errorText(_ status: UInt8) -> String {
        switch status {
        case 0: return "成功"
        case 1: return "车机拒绝请求（参数错误）"
        case 2: return "车辆正在行驶，请停车后重试"
        case 3: return "主题槽位已满，请先删除旧主题"
        case 4: return "车机写入 /data 分区失败"
        case 5: return "数据块 CRC 校验失败"
        case 6: return "主题包格式无效（非 NTM1）"
        case 7: return "车机正在刷写固件，暂时无法管理主题"
        default: return "车机返回错误状态 \(status)"
        }
    }

    private static func readBoundedCString(_ bytes: [UInt8]) -> String {
        if let end = bytes.firstIndex(of: 0) {
            return String(decoding: bytes[0..<end], as: UTF8.self)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func littleEndian32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ]
    }

    private static func readU32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readI32LE(_ bytes: [UInt8], _ offset: Int) -> Int32 {
        Int32(bitPattern: readU32LE(bytes, offset))
    }
}
