import XCTest
@testable import NinebotDebugCore

final class TftWifiProtocolTests: XCTestCase {
    // MARK: - Wi-Fi OTA frames

    func testFrameLayoutAndChecksum() {
        let frame = TftWifiProtocol.frame(cmd: TftWifiProtocol.cmdWrite, index: 7, payload: [0x01, 0x02, 0x03])
        XCTAssertEqual(Array(frame[0..<2]), [0x5A, 0xA5])
        XCTAssertEqual(frame[2], 3)
        XCTAssertEqual(frame[3], 0x3E)
        XCTAssertEqual(frame[4], 0x23)
        XCTAssertEqual(frame[5], 8)
        XCTAssertEqual(frame[6], 7)
        XCTAssertEqual(frame.count, 12, "payload 3 bytes → 3 + 7 + 2 = 12")
        let expected = TftWifiProtocol.checksum16(frame, start: 2, endExclusive: 10)
        let actual = Int(frame[10]) | (Int(frame[11]) << 8)
        XCTAssertEqual(expected, actual)
    }

    func testPopFramesSkipsGarbageAndValidatesChecksum() {
        var ack = TftWifiProtocol.frame(cmd: TftWifiProtocol.cmdBegin, index: 0, payload: [0x10, 0x00, 0x00])
        var buffer: [UInt8] = [0x00, 0xFF, 0x5A]
        buffer.append(contentsOf: ack)
        // 损坏校验和的帧必须被丢弃
        ack[ack.count - 1] ^= 0xFF
        buffer.append(contentsOf: ack)
        let frames = TftWifiProtocol.popFrames(from: &buffer)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].cmd, TftWifiProtocol.cmdBegin)
        XCTAssertEqual(frames[0].status, 0)
        XCTAssertEqual(frames[0].payload, [0x10, 0x00, 0x00])
    }

    // MARK: - D2X5 container

    func testValidD2X5PackagePassesEveryGate() throws {
        let package = try TftOtaPackage.validate(Self.makeD2X5Package())
        XCTAssertEqual(package.partitions.count, 4)
        XCTAssertEqual(package.firmwareVersion, TftOtaPackage.expectedFirmwareVersion)
        XCTAssertEqual(package.md5, MD5.hash(package.data))
        XCTAssertEqual(package.iapCRC, NinebotFrames.iapCRC(package.data))
        XCTAssertTrue(package.partitions.contains { $0.name == "nuttx_a7_psram_xip.bin" })
    }

    func testWrongFirmwareVersionRejected() {
        var bytes = Self.makeD2X5Package()
        bytes[20] = 0x00
        bytes[21] = 0x02
        bytes[22] = 0x04
        bytes[23] = 0x00
        XCTAssertThrowsError(try TftOtaPackage.validate(bytes)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("2.5.15"))
        }
    }

    func testExtraZipEntryRejected() {
        var entries = Self.makePartitionEntries()
        entries.append(("readme.txt", Array("hello".utf8)))
        let bytes = Self.wrapD2X5(zip: Self.buildZip(entries))
        XCTAssertThrowsError(try TftOtaPackage.validate(bytes)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("额外文件"))
        }
    }

    func testCorruptedPartitionMd5Rejected() {
        var entries = Self.makePartitionEntries()
        if let index = entries.firstIndex(where: { $0.0 == "nuttx_a7.bin" }) {
            var bytes = entries[index].1
            bytes[100] ^= 0xFF
            entries[index] = ("nuttx_a7.bin", bytes)
        }
        let bytes = Self.wrapD2X5(zip: Self.buildZip(entries))
        XCTAssertThrowsError(try TftOtaPackage.validate(bytes)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("MD5"))
        }
    }

    // MARK: - NTM1 theme container

    func testThemePackageHeaderRoundTrip() throws {
        let payload = [UInt8](repeating: 0x5A, count: 512)
        let data = Self.makeTheme(payload: payload)
        let theme = try ThemePackage.validate(data)
        XCTAssertEqual(theme.slug, "eva_system01")
        XCTAssertEqual(theme.title, "EVA 战术蜂窝")
        XCTAssertEqual(theme.totalBytes, data.count)
        XCTAssertEqual(theme.fullCRC32, CRC32.checksum(data))
        XCTAssertEqual(theme.slugBytes20.count, 20)
        XCTAssertEqual(Array(theme.slugBytes20.prefix(5)), Array("eva_s".utf8))
    }

    func testThemeWrongCanvasRejected() {
        var data = Self.makeTheme(payload: [1, 2, 3])
        data[20] = 0x20 // 640 宽
        data[21] = 0x02
        XCTAssertThrowsError(try ThemePackage.validate(data))
    }

    func testThemeCorruptedPayloadRejected() {
        var data = Self.makeTheme(payload: [9, 9, 9, 9])
        data[data.count - 1] ^= 0xFF
        XCTAssertThrowsError(try ThemePackage.validate(data))
    }

    // MARK: - MTH1

    func testMthPacketLayout() {
        let packet = MthProtocol.packet(
            op: MthProtocol.opBegin,
            slot: 1,
            reqId: 0x1122_3344,
            offset: 0,
            length: 4096,
            crc32: 0xDEAD_BEEF,
            payload: [0x41, 0x42]
        )
        XCTAssertEqual(packet.count, MthProtocol.headerSize + 2)
        XCTAssertEqual(Array(packet[0..<4]), Array("MTH1".utf8))
        XCTAssertEqual(packet[4], 1)
        XCTAssertEqual(packet[5], MthProtocol.opBegin)
        XCTAssertEqual(packet[6], 1)
        XCTAssertEqual(packet[7], 0)
        XCTAssertEqual(NinebotFrames.readIntLE(packet, 8), 0x1122_3344)
        XCTAssertEqual(NinebotFrames.readIntLE(packet, 12), 0)
        XCTAssertEqual(NinebotFrames.readIntLE(packet, 16), 4096)
        XCTAssertEqual(packet[24], 0x41)
        XCTAssertEqual(packet[25], 0x42)
    }

    func testMthResponseParsing() throws {
        var response: [UInt8] = Array("MTH1".utf8)
        response += [1, MthProtocol.opData | 0x80, 3, 0]
        response += Self.le32(1001)
        response += Self.le32(768)
        response += Self.le32(384)
        response += Self.le32(0x0102_0304)
        let parsed = try MthProtocol.parse(response, expecting: MthProtocol.opData, reqId: 1001)
        XCTAssertEqual(parsed.slot, 3)
        XCTAssertEqual(parsed.status, 0)
        XCTAssertEqual(parsed.offset, 768)
        XCTAssertEqual(parsed.length, 384)
        XCTAssertEqual(parsed.crc32, 0x0102_0304)
    }

    func testMthErrorStatusThrows() {
        var response: [UInt8] = Array("MTH1".utf8)
        response += [1, MthProtocol.opCommit | 0x80, 2, 3]
        response += Self.le32(7)
        response += [UInt8](repeating: 0, count: 12)
        XCTAssertThrowsError(try MthProtocol.parse(response, expecting: MthProtocol.opCommit, reqId: 7)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("槽位已满"))
        }
    }

    // MARK: - MTH1 v1.6.5 additions

    func testHelloTreatsZeroMaxBytesAsUnlimited() throws {
        let response = Self.mthResponse(op: MthProtocol.opHello, reqId: 9, offset: 0, length: 1)
        let limits = try MthProtocol.parseHello(response)
        XCTAssertEqual(limits.maxThemeBytes, 0)
        XCTAssertEqual(limits.abi, 1)
    }

    func testHelloRejectsForeignAbi() {
        let response = Self.mthResponse(op: MthProtocol.opHello, reqId: 9, offset: 1_048_576, length: 2)
        XCTAssertThrowsError(try MthProtocol.parseHello(response))
    }

    func testCatalogCarriesVerifiedFlagAndSequence() throws {
        var body = [UInt8](repeating: 0, count: 512)
        body[0] = 1 // used
        body[3] = 1 // verified
        let size = Self.le32(1024)
        for index in 0..<4 { body[4 + index] = size[index] }
        let crc = Self.le32(0xDEAD_BEEF)
        for index in 0..<4 { body[8 + index] = crc[index] }
        for (index, byte) in Array("eva".utf8).enumerated() { body[12 + index] = byte }
        for (index, byte) in Array("EVA".utf8).enumerated() { body[32 + index] = byte }

        // 第二个槽位：写过但没转正
        body[64] = 1
        let pendingSize = Self.le32(512)
        for index in 0..<4 { body[68 + index] = pendingSize[index] }

        let response = Self.mthResponse(
            op: MthProtocol.opList,
            slot: 0,
            reqId: 3,
            offset: 2,
            length: 512,
            crc32: 77,
            payload: body
        )
        let catalog = try MthProtocol.parseCatalog(response)
        XCTAssertEqual(catalog.activeSlot, 0)
        XCTAssertEqual(catalog.activeState, 2)
        XCTAssertEqual(catalog.sequence, 77)
        XCTAssertTrue(catalog.slots[0].used)
        XCTAssertTrue(catalog.slots[0].verified)
        XCTAssertEqual(catalog.slots[0].size, 1024)
        XCTAssertEqual(catalog.slots[0].crc32, 0xDEAD_BEEF)
        XCTAssertEqual(catalog.slots[0].slug, "eva")
        XCTAssertEqual(catalog.slots[0].title, "EVA")
        XCTAssertFalse(catalog.slots[0].isPendingPromotion)
        XCTAssertTrue(catalog.slots[1].isPendingPromotion)
    }

    func testCatalogUdpPagesMerge() throws {
        let page0 = Self.mthResponse(
            op: MthProtocol.opList,
            slot: 1,
            reqId: 8,
            offset: 2,
            length: 256,
            crc32: 42,
            payload: [UInt8](repeating: 0xAA, count: 256)
        )
        let page1 = Self.mthResponse(
            op: MthProtocol.opList,
            slot: 1,
            reqId: 9,
            offset: 2,
            length: 256,
            crc32: 42,
            payload: [UInt8](repeating: 0xBB, count: 256)
        )
        let merged = try MthProtocol.mergeCatalogPages(page0, page1)
        XCTAssertEqual(merged.length, 512)
        XCTAssertEqual(merged.payload.count, 512)
        XCTAssertEqual(merged.payload[0], 0xAA)
        XCTAssertEqual(merged.payload[256], 0xBB)
        let catalog = try MthProtocol.parseCatalog(merged)
        XCTAssertEqual(catalog.activeSlot, 1)
        XCTAssertEqual(catalog.sequence, 42)

        let stale = Self.mthResponse(
            op: MthProtocol.opList,
            slot: 1,
            reqId: 10,
            offset: 3,
            length: 256,
            crc32: 42,
            payload: [UInt8](repeating: 0xBB, count: 256)
        )
        XCTAssertThrowsError(try MthProtocol.mergeCatalogPages(page0, stale))
    }

    func testFsStatParsing() throws {
        var payload = [UInt8](repeating: 0, count: 48)
        func put(_ value: UInt32, _ offset: Int) {
            let bytes = Self.le32(value)
            for index in 0..<4 { payload[offset + index] = bytes[index] }
        }
        put(8_388_608, 0)
        put(5_000_000, 4)
        put(3_388_608, 8)
        put(2_000_000, 12)
        put(300_000, 16)
        payload[20] = 0x00
        payload[21] = 0x10 // 4096
        payload[22] = 12
        payload[23] = 3

        let response = Self.mthResponse(
            op: MthProtocol.opFsStat,
            slot: 4,
            reqId: 5,
            offset: 4096,
            length: 48,
            payload: payload
        )
        let stat = try MthProtocol.parseFsStat(response)
        XCTAssertEqual(stat.totalBytes, 8_388_608)
        XCTAssertEqual(stat.freeBytes, 5_000_000)
        XCTAssertEqual(stat.usedBytes, 3_388_608)
        XCTAssertEqual(stat.miosBytes, 2_000_000)
        XCTAssertEqual(stat.orphanBytes, 300_000)
        XCTAssertEqual(stat.blockSize, 4096)
        XCTAssertEqual(stat.miosFiles, 12)
        XCTAssertEqual(stat.orphanFiles, 3)
        XCTAssertEqual(stat.reclaimedBytes, 4096)
        XCTAssertEqual(stat.reclaimedFiles, 4)
        XCTAssertEqual(stat.usedFraction, Double(3_388_608) / Double(8_388_608), accuracy: 0.0001)
    }

    func testFsListPageParsing() throws {
        var payload = [UInt8](repeating: 0, count: 144)
        payload[4] = 1 // isDir
        payload[5] = MthProtocol.fsTagProtected
        for (index, byte) in Array("themes".utf8).enumerated() { payload[8 + index] = byte }

        let base = 72
        let size = Self.le32(2048)
        for index in 0..<4 { payload[base + index] = size[index] }
        payload[base + 5] = MthProtocol.fsTagOrphan
        for (index, byte) in Array("a.ntm".utf8).enumerated() { payload[base + 8 + index] = byte }

        let response = Self.mthResponse(
            op: MthProtocol.opFsList,
            slot: 1,
            reqId: 7,
            offset: 2,
            length: 144,
            payload: payload
        )
        let page = try MthProtocol.parseFsPage(response, dirPath: "/data/mios")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.entries.count, 2)
        XCTAssertEqual(page.entries[0].name, "themes")
        XCTAssertEqual(page.entries[0].path, "/data/mios/themes")
        XCTAssertTrue(page.entries[0].isDir)
        XCTAssertEqual(page.entries[0].tagText, "MiOS 保护")
        XCTAssertFalse(page.entries[0].isDeletable)
        XCTAssertEqual(page.entries[1].path, "/data/mios/a.ntm")
        XCTAssertEqual(page.entries[1].size, 2048)
        XCTAssertEqual(page.entries[1].tagText, "可清理残留")
        XCTAssertTrue(page.entries[1].isDeletable)
    }

    func testFsListRejectsInconsistentPage() {
        let response = Self.mthResponse(
            op: MthProtocol.opFsList,
            slot: 0,
            reqId: 7,
            offset: 4,
            length: 72,
            payload: [UInt8](repeating: 0, count: 72)
        )
        XCTAssertThrowsError(try MthProtocol.parseFsPage(response, dirPath: "/data"))
    }

    func testNormalizeDataPathGuardsEscapes() throws {
        XCTAssertEqual(try MthProtocol.normalizeDataPath("/data/mios/", allowRoot: false), "/data/mios")
        XCTAssertThrowsError(try MthProtocol.normalizeDataPath("/data", allowRoot: false))
        XCTAssertThrowsError(try MthProtocol.normalizeDataPath("/data/../etc", allowRoot: false))
        XCTAssertThrowsError(try MthProtocol.normalizeDataPath("/data//mios", allowRoot: false))
        XCTAssertEqual(try MthProtocol.normalizeDataPath("/data", allowRoot: true), "/data")
    }

    func testEnospcStatusCarriesRemainingBytes() {
        var response: [UInt8] = Array("MTH1".utf8)
        response += [1, MthProtocol.opData | 0x80, 2, 8]
        response += Self.le32(11)
        response += Self.le32(20_480)
        response += [UInt8](repeating: 0, count: 8)
        XCTAssertThrowsError(try MthProtocol.parse(response, expecting: MthProtocol.opData, reqId: 11)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("剩余"))
            XCTAssertEqual((error as? MthProtocol.MthStatusError)?.status, 8)
        }
    }

    func testNoMemoryStatusIsFatalPolicyError() {
        let status = MthProtocol.MthStatusError(status: 9, slot: 0, offset: 0)
        XCTAssertTrue(status.isFatalUploadPolicy)
        XCTAssertFalse(status.isBadRequest)
        XCTAssertTrue("\(status.localizedDescription)".contains("运行内存"))
        XCTAssertTrue(MthProtocol.MthStatusError(status: 1, slot: 0, offset: 0).isBadRequest)
        XCTAssertFalse(MthProtocol.MthStatusError(status: 5, slot: 0, offset: 0).isFatalUploadPolicy)
    }

    func testThemeCeilingRaisedToOneMegabyte() throws {
        let medium = Self.makeTheme(payload: [UInt8](repeating: 0x11, count: 393_216))
        XCTAssertNoThrow(try ThemePackage.validate(medium), "v1.6.5 起 384 KB 以上仍合法")

        let oversized = Self.makeTheme(payload: [UInt8](repeating: 0x22, count: ThemePackage.maxBytes))
        XCTAssertThrowsError(try ThemePackage.validate(oversized)) { error in
            XCTAssertTrue("\(error.localizedDescription)".contains("1 MB"))
        }
    }

    // MARK: - Helpers

    private static func mthResponse(
        op: UInt8,
        slot: UInt8 = 0,
        status: UInt8 = 0,
        reqId: UInt32,
        offset: Int32 = 0,
        length: Int32 = 0,
        crc32: UInt32 = 0,
        payload: [UInt8] = []
    ) -> MthProtocol.Response {
        MthProtocol.Response(
            op: op | 0x80,
            slot: slot,
            status: status,
            reqId: reqId,
            offset: offset,
            length: length,
            crc32: crc32,
            payload: payload
        )
    }

    private static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ]
    }

    private static func be32(_ value: UInt32) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
    }

    private static func putBE32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        let encoded = be32(value)
        for index in 0..<4 { bytes[offset + index] = encoded[index] }
    }

    private static func putLE32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
        let encoded = le32(value)
        for index in 0..<4 { bytes[offset + index] = encoded[index] }
    }

    private static func readBE32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func buildZip(_ entries: [(String, [UInt8])]) -> [UInt8] {
        var local: [UInt8] = []
        var central: [UInt8] = []
        for (name, data) in entries {
            let nameBytes = Array(name.utf8)
            let crc = CRC32.checksum(data)
            let offset = UInt32(local.count)

            var header: [UInt8] = le32(0x0403_4B50)
            header += le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            header += le32(crc) + le32(UInt32(data.count)) + le32(UInt32(data.count))
            header += le16(UInt16(nameBytes.count)) + le16(0)
            header += nameBytes + data
            local += header

            var record: [UInt8] = le32(0x0201_4B50)
            record += le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0)
            record += le32(crc) + le32(UInt32(data.count)) + le32(UInt32(data.count))
            record += le16(UInt16(nameBytes.count)) + le16(0) + le16(0) + le16(0) + le16(0)
            record += le32(0) + le32(offset)
            record += nameBytes
            central += record
        }
        var archive = local + central
        archive += le32(0x0605_4B50) + le16(0) + le16(0)
        archive += le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        archive += le32(UInt32(central.count)) + le32(UInt32(local.count)) + le16(0)
        return archive
    }

    private static func makePartitionEntries() -> [(String, [UInt8])] {
        // ota / ap: BES footer magic in the last 8 bytes.
        var ota = [UInt8](repeating: 0x11, count: 2048)
        ota[0] = 0x1C; ota[1] = 0xEC; ota[2] = 0x57; ota[3] = 0xBE
        ota[2040] = 0x1D; ota[2041] = 0x34; ota[2042] = 0x57; ota[2043] = 0xBE

        var ap = [UInt8](repeating: 0x22, count: 2048)
        ap[2040] = 0x1D; ap[2041] = 0x34; ap[2042] = 0x57; ap[2043] = 0xBE

        // a7: 32-bit BE length header + 4-byte aligned payload.
        var a7 = [UInt8](repeating: 0x33, count: 1028)
        putBE32(&a7, 0, 1024)

        // xip: must satisfy MMU RX / PSRAM heap / ROMFS gates.
        var xip = [UInt8](repeating: 0x44, count: 4_460_548)
        putBE32(&xip, 0, UInt32(xip.count - 4))
        putLE32(&xip, 87_200, 877_924_352)
        putLE32(&xip, 1_393_436, 877_924_352)
        let romfs = Array("-rom1fs-".utf8)
        for (index, byte) in romfs.enumerated() { xip[3_429_580 + index] = byte }
        var sum: UInt32 = 0
        for index in 0..<127 {
            sum = sum &+ readBE32(xip, 3_429_580 + index * 4)
        }
        putBE32(&xip, 3_429_580 + 127 * 4, 0 &- sum)

        return [
            ("nuttx_ota.bin", ota),
            ("nuttx_ota.bin.md5", MD5.hash(ota)),
            ("nuttx_ap.bin", ap),
            ("nuttx_ap.bin.md5", MD5.hash(ap)),
            ("nuttx_a7.bin", a7),
            ("nuttx_a7.bin.md5", MD5.hash(a7)),
            ("nuttx_a7_psram_xip.bin", xip),
            ("nuttx_a7_psram_xip.bin.md5", MD5.hash(xip))
        ]
    }

    private static func wrapD2X5(zip: [UInt8]) -> [UInt8] {
        var header = [UInt8](repeating: 0, count: 128)
        header[0] = 0x44; header[1] = 0x32; header[2] = 0x58; header[3] = 0x35
        let fixed: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
        for (index, byte) in fixed.enumerated() { header[4 + index] = byte }
        let length = be32(128)
        for index in 0..<4 { header[16 + index] = length[index] }
        let version = be32(TftOtaPackage.expectedFirmwareVersion)
        for index in 0..<4 { header[20 + index] = version[index] }
        return header + zip
    }

    private static func makeD2X5Package() -> [UInt8] {
        wrapD2X5(zip: buildZip(makePartitionEntries()))
    }

    private static func makeTheme(payload: [UInt8]) -> [UInt8] {
        let total = 128 + payload.count
        var header = [UInt8](repeating: 0, count: 128)
        let magic = le32(ThemePackage.magic)
        for index in 0..<4 { header[index] = magic[index] }
        let headerSize = le16(UInt16(ThemePackage.headerSize))
        header[4] = headerSize[0]; header[5] = headerSize[1]
        let abi = le16(UInt16(ThemePackage.abiVersion))
        header[6] = abi[0]; header[7] = abi[1]
        let totalBytes = le32(UInt32(total))
        for index in 0..<4 { header[8 + index] = totalBytes[index] }
        let payloadCRC = le32(CRC32.checksum(payload))
        for index in 0..<4 { header[12 + index] = payloadCRC[index] }
        let width = le16(UInt16(ThemePackage.canvasWidth))
        header[20] = width[0]; header[21] = width[1]
        let height = le16(UInt16(ThemePackage.canvasHeight))
        header[22] = height[0]; header[23] = height[1]

        let slug = Array("eva_system01".utf8)
        for (index, byte) in slug.enumerated() { header[28 + index] = byte }
        let title = Array("EVA 战术蜂窝".utf8)
        for (index, byte) in title.enumerated() { header[48 + index] = byte }

        header[16] = 0; header[17] = 0; header[18] = 0; header[19] = 0
        let headerCRC = le32(CRC32.checksum(header))
        for index in 0..<4 { header[16 + index] = headerCRC[index] }
        return header + payload
    }
}
