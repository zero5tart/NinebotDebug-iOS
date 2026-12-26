import Foundation

/// MTH1 request/response protocol of the TFT theme service (TCP/UDP 16869),
/// reverse engineered from `com.mios.flasher.ThemeUploadClient` (v1.6.5 and
/// v1.7.0 are byte-identical in this class).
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
    /// v1.6.5 raises the per-theme ceiling from 384 KB to 1 MB.
    public static let maxThemeBytes = 1_048_576

    public static let opHello: UInt8 = 1
    public static let opList: UInt8 = 2
    public static let opBegin: UInt8 = 16
    public static let opData: UInt8 = 17
    public static let opCommit: UInt8 = 18
    public static let opAbort: UInt8 = 19
    public static let opSelect: UInt8 = 32
    public static let opDelete: UInt8 = 33
    public static let opFsStat: UInt8 = 48
    public static let opFsList: UInt8 = 49
    public static let opFsDelete: UInt8 = 50

    /// FS_STAT with `slot = 1` also purges orphaned `/data/mios` leftovers.
    public static let fsStatCleanSlot: UInt8 = 1
    /// FS_DELETE only accepts dangerous system paths when `slot` carries this.
    public static let fsDeleteSystemToken: UInt8 = 165
    public static let fsPageEntries = 4
    public static let fsEntryBytes = 72

    public static let fsTagSystem: UInt8 = 0
    public static let fsTagProtected: UInt8 = 1
    public static let fsTagOrphan: UInt8 = 2
    public static let fsTagExtra: UInt8 = 3

    /// Slots marked `used` without the verified bit come from an interrupted
    /// upload: the cluster wrote the data but never promoted it.
    public static let slotFlagVerified: UInt8 = 1

    /// Ops the cluster treats as flash writes: TCP gets a 20 s timeout and UDP
    /// retries with a 4 s per-attempt window.
    public static let flashOps: Set<UInt8> = [opCommit, opSelect, opDelete, opFsStat, opFsList, opFsDelete]

    public struct Response {
        public let op: UInt8
        public let slot: UInt8
        public let status: UInt8
        public let reqId: UInt32
        /// For DATA this is the next expected offset (resume point); for LIST it
        /// carries the active state; for COMMIT the installed slot; for SELECT
        /// the active slot; for FS_STAT/FS_DELETE the reclaimed bytes.
        public let offset: Int32
        public let length: Int32
        public let crc32: UInt32
        public let payload: [UInt8]

        public var isSuccess: Bool { status == 0 }
    }

    /// Non-zero `status` reply. Carries the extra fields the cluster uses to
    /// explain the failure (e.g. remaining bytes for ENOSPC).
    public struct MthStatusError: LocalizedError, Equatable {
        public let status: UInt8
        public let slot: UInt8
        public let offset: Int32

        public var errorDescription: String? {
            errorText(status, slot: slot, offset: offset)
        }

        public var isBadRequest: Bool { status == 1 }

        /// 2/3/6/7/8/9 mean the cluster refuses this upload outright; retrying
        /// the same package cannot help.
        public var isFatalUploadPolicy: Bool {
            [2, 3, 6, 7, 8, 9].contains(Int(status))
        }
    }

    public struct Slot {
        public let slot: Int
        public let used: Bool
        public let flags: UInt8
        public let verified: Bool
        public let size: Int
        public let crc32: UInt32
        public let slug: String
        public let title: String

        /// Written but never promoted: the cluster will discard it on reboot.
        public var isPendingPromotion: Bool { used && !verified }
    }

    public struct Catalog {
        public let activeSlot: Int
        /// 0 = built-in theme, 1 = trial slot in its protection window,
        /// 2 = confirmed, 3 = temporary fallback to built-in (retryable).
        public let activeState: Int32
        public let sequence: UInt32
        public let slots: [Slot]
    }

    public struct FsStat {
        public let totalBytes: Int
        public let freeBytes: Int
        public let usedBytes: Int
        public let miosBytes: Int
        public let orphanBytes: Int
        public let blockSize: Int
        public let miosFiles: Int
        public let orphanFiles: Int
        /// Only meaningful when the request asked the cluster to clean.
        public let reclaimedBytes: Int
        public let reclaimedFiles: Int

        public var usedFraction: Double {
            guard totalBytes > 0 else { return 0 }
            return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
        }

        public var miosFraction: Double {
            guard totalBytes > 0 else { return 0 }
            return min(1, Double(miosBytes) / Double(totalBytes))
        }

        public var orphanFraction: Double {
            guard totalBytes > 0 else { return 0 }
            return min(1, Double(orphanBytes) / Double(totalBytes))
        }
    }

    public struct FsEntry: Identifiable {
        public let name: String
        public let path: String
        public let size: Int
        public let isDir: Bool
        public let tag: UInt8

        public var id: String { path }

        public var tagText: String {
            switch tag {
            case MthProtocol.fsTagProtected: return "MiOS 保护"
            case MthProtocol.fsTagOrphan: return "可清理残留"
            case MthProtocol.fsTagExtra: return "额外目录"
            default: return "系统"
            }
        }

        /// The iOS side only ever deletes inside the theme root and never the
        /// protected (in-use) entries; everything else stays read-only.
        public var isDeletable: Bool {
            path.hasPrefix("/data/mios/")
                && path.count > "/data/mios/".count
                && tag != MthProtocol.fsTagProtected
                && tag != MthProtocol.fsTagSystem
        }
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
            throw MthStatusError(status: status, slot: bytes[6], offset: readI32LE(bytes, 12))
        }
        return response
    }

    /// HELLO reply: `offset` carries the cluster's max theme bytes (0 = no
    /// advertised ceiling on older firmware), `length` carries the NTM ABI.
    public static func parseHello(_ response: Response) throws -> (maxThemeBytes: Int, abi: Int) {
        let maxBytes = Int(response.offset)
        let abi = Int(response.length)
        guard abi == 1 else {
            throw ThemePackageError.invalid("车机 NTM ABI 版本不匹配：\(abi)")
        }
        return (max(maxBytes, 0), abi)
    }

    /// LIST reply: `slot` = active slot, `offset` = active state, `length` =
    /// directory length, `crc32` = catalog sequence, payload = 8 x 64-byte slots.
    public static func parseCatalog(_ response: Response) throws -> Catalog {
        let body = response.payload
        let activeSlot = Int(response.slot)
        let activeState = response.offset & 0xFF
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
            let verified = (body[base + 3] & slotFlagVerified) != 0
            let size = Int(readI32LE(body, base + 4))
            let crc = readU32LE(body, base + 8)
            let slug = readBoundedCString(Array(body[(base + 12)..<(base + 32)]))
            let title = readBoundedCString(Array(body[(base + 32)..<(base + 64)]))
            slots.append(Slot(
                slot: index,
                used: used,
                flags: flags,
                verified: verified,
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

    /// UDP only carries 256-byte payloads, so a 512-byte directory is fetched
    /// as two pages. Both pages must agree on slot / active state / sequence.
    public static func mergeCatalogPages(_ page0: Response, _ page1: Response) throws -> Response {
        guard page0.length == 256, page1.length == 256 else {
            throw ThemePackageError.invalid("UDP 分页目录长度异常（\(page0.length)/\(page1.length)）")
        }
        guard page0.slot == page1.slot, page0.offset == page1.offset, page0.crc32 == page1.crc32 else {
            throw ThemePackageError.invalid("UDP 分页目录前后不一致，请重试")
        }
        let payload = Array(page0.payload.prefix(256)) + Array(page1.payload.prefix(256))
        return Response(
            op: page1.op,
            slot: page1.slot,
            status: 0,
            reqId: page1.reqId,
            offset: page1.offset,
            length: 512,
            crc32: page1.crc32,
            payload: payload
        )
    }

    /// FS_STAT reply payload (48 B): total/free/used/mios/orphan bytes, block
    /// size (u16), mios/orphan file counts.
    public static func parseFsStat(_ response: Response) throws -> FsStat {
        let body = response.payload
        guard response.length >= 24, body.count >= 24 else {
            throw ThemePackageError.invalid("/data 分区统计返回长度异常（\(body.count + headerSize) B）")
        }
        let blockSize = Int(readU16LE(body, 20))
        return FsStat(
            totalBytes: Int(readU32LE(body, 0)),
            freeBytes: Int(readU32LE(body, 4)),
            usedBytes: Int(readU32LE(body, 8)),
            miosBytes: Int(readU32LE(body, 12)),
            orphanBytes: Int(readU32LE(body, 16)),
            blockSize: blockSize,
            miosFiles: Int(body[22]),
            orphanFiles: Int(body[23]),
            reclaimedBytes: max(0, Int(response.offset)),
            reclaimedFiles: Int(response.slot)
        )
    }

    /// FS_LIST page: `slot` = hasMore, `offset` = entry count (<= 4), `length`
    /// = payload bytes. Each entry is 72 B: size(i32) isDir tag name[64].
    public static func parseFsPage(
        _ response: Response,
        dirPath: String
    ) throws -> (entries: [FsEntry], hasMore: Bool) {
        let count = Int(response.offset)
        let byteCount = Int(response.length)
        let body = response.payload
        guard count >= 0, count <= fsPageEntries, byteCount >= count * fsEntryBytes,
              body.count >= count * fsEntryBytes else {
            throw ThemePackageError.invalid("目录分页返回异常（cnt=\(count), len=\(body.count + headerSize)）")
        }
        var entries: [FsEntry] = []
        for index in 0..<count {
            let base = index * fsEntryBytes
            let size = Int(readI32LE(body, base))
            let isDir = body[base + 4] != 0
            let tag = body[base + 5]
            let name = readBoundedCString(Array(body[(base + 8)..<(base + fsEntryBytes)]))
            guard !name.isEmpty, name != ".", name != ".." else { continue }
            let parent = dirPath.hasSuffix("/") ? String(dirPath.dropLast()) : dirPath
            entries.append(FsEntry(
                name: name,
                path: parent == "/data" ? "/data/\(name)" : "\(parent)/\(name)",
                size: size,
                isDir: isDir,
                tag: tag
            ))
        }
        return (entries, response.slot != 0)
    }

    /// Same normalisation the Android client applies before touching `/data`.
    public static func normalizeDataPath(_ path: String, allowRoot: Bool) throws -> String {
        var value = path.trimmingCharacters(in: .whitespaces)
        while value.count > 5, value.hasSuffix("/") {
            value.removeLast()
        }
        if value == "/data" {
            guard allowRoot else {
                throw ThemePackageError.invalid("禁止操作 /data 根目录")
            }
            return value
        }
        guard value.hasPrefix("/data/"), !value.contains("//"), !value.contains("/../"),
              !value.hasSuffix("/.."), !value.contains("/./"), !value.hasSuffix("/.") else {
            throw ThemePackageError.invalid("仅允许访问 /data 分区下的合法路径：\(path)")
        }
        return value
    }

    public static func cStringBytes(_ text: String) -> [UInt8] {
        Array(text.utf8) + [0]
    }

    public static func errorText(_ status: UInt8, slot: UInt8 = 0, offset: Int32 = 0) -> String {
        switch status {
        case 0: return "成功"
        case 1: return "车机拒绝请求（参数错误或槽位身份已变化）"
        case 2: return "车速未归零（>0.5 km/h），行车安全锁已拦截主题写入"
        case 3: return "主题槽位已满（最多 8 个），请先删除旧主题"
        case 4: return "车机 /data 分区读写失败（status=4, slot=\(slot), offset=\(offset)）"
        case 5: return "传输 CRC32 校验失败"
        case 6: return "车机拒绝了该主题包（NTM1 格式或指令越界校验未通过）"
        case 7: return "车机正在升级固件，暂不可管理主题"
        case 8:
            if offset > 0 {
                let remaining = String(format: "%.1f", Double(offset) / 1024)
                return "车机 /data 分区剩余空间不足（剩余 \(remaining) KB），请清理残留或删除旧主题"
            }
            return "车机 /data 分区剩余空间不足（ENOSPC），请清理残留或删除旧主题"
        case 9: return "车机运行内存不足，请退出设置/音乐等卡片回到主仪表或重启车机后重试"
        default: return "车机返回错误状态 \(status)（slot=\(slot), offset=\(offset)）"
        }
    }

    public static func activeStateText(_ state: Int32) -> String {
        switch state {
        case 0: return "内置主题"
        case 1: return "试跑保护中"
        case 2: return "已确认"
        case 3: return "临时回退内置（可重试）"
        default: return "未知状态 \(state)"
        }
    }

    private static func readBoundedCString(_ bytes: [UInt8]) -> String {
        if let end = bytes.firstIndex(of: 0) {
            return String(decoding: bytes[0..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    private static func littleEndian32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ]
    }

    private static func readU16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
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
