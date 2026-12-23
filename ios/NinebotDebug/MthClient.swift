import Foundation
import Darwin
import NinebotDebugCore

/// Transport abstraction for the MTH1 theme service.
protocol MthTransport: AnyObject {
    var label: String { get }
    /// TCP keeps one long-lived stream; UDP is stateless datagrams.
    var isStream: Bool { get }
    func exchange(
        packet: [UInt8],
        op: UInt8,
        reqId: UInt32,
        timeout: TimeInterval
    ) throws -> MthProtocol.Response
    func close()
}

final class MthTcpTransport: MthTransport {
    private let socket: TcpSocket

    init(host: String, timeout: TimeInterval) throws {
        socket = try TcpSocket(host: host, port: MthProtocol.port, timeout: timeout)
    }

    var label: String { "TCP 16869" }
    var isStream: Bool { true }

    func exchange(
        packet: [UInt8],
        op: UInt8,
        reqId: UInt32,
        timeout: TimeInterval
    ) throws -> MthProtocol.Response {
        try socket.send(MthProtocol.lengthPrefix(packet))
        let header = try readExact(4, timeout: timeout)
        let length = Int(header[0]) | (Int(header[1]) << 8) | (Int(header[2]) << 16) | (Int(header[3]) << 24)
        guard length >= MthProtocol.headerSize, length <= 1200 else {
            throw ThemePackageError.invalid("TCP 16869 返回帧长度异常：\(length)")
        }
        let body = try readExact(length, timeout: timeout)
        return try MthProtocol.parse(body, expecting: op, reqId: reqId)
    }

    func close() { socket.close() }

    private func readExact(_ count: Int, timeout: TimeInterval) throws -> [UInt8] {
        var output: [UInt8] = []
        let deadline = Date().addingTimeInterval(timeout)
        while output.count < count {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw TcpSocketError.timeout }
            if let chunk = try socket.receive(timeout: min(remaining, 2.0)) {
                output.append(contentsOf: chunk)
                continue
            }
            if Date() >= deadline { throw TcpSocketError.timeout }
        }
        return Array(output.prefix(count))
    }
}

/// One datagram per `exchange`; the session loops the retries so a retransmit
/// keeps the same reqId, exactly like the Android client.
final class MthUdpTransport: MthTransport {
    private var fd: Int32 = -1
    private var target = sockaddr_storage()
    private var targetLength: socklen_t = 0

    init(host: String) throws {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(MthProtocol.port), &hints, &info) == 0, let head = info else {
            throw TcpSocketError.resolve(host)
        }
        defer { freeaddrinfo(head) }
        let candidate = head.pointee
        fd = socket(candidate.ai_family, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw TcpSocketError.connect("\(host):\(MthProtocol.port)") }
        targetLength = candidate.ai_addrlen
        withUnsafeMutableBytes(of: &target) { destination in
            destination.copyMemory(
                from: UnsafeRawBufferPointer(start: candidate.ai_addr, count: Int(candidate.ai_addrlen))
            )
        }
    }

    deinit { close() }

    var label: String { "UDP 16869" }
    var isStream: Bool { false }

    func exchange(
        packet: [UInt8],
        op: UInt8,
        reqId: UInt32,
        timeout: TimeInterval
    ) throws -> MthProtocol.Response {
        guard fd >= 0 else { throw TcpSocketError.closed }
        let sent = withUnsafePointer(to: &target) { pointer -> Int in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                sendto(fd, packet, packet.count, 0, address, targetLength)
            }
        }
        guard sent == packet.count else { throw TcpSocketError.write }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            applyReceiveTimeout(min(0.4, max(0.05, deadline.timeIntervalSinceNow)))
            var buffer = [UInt8](repeating: 0, count: 1200)
            let received = recv(fd, &buffer, buffer.count, 0)
            guard received >= MthProtocol.headerSize else { continue }
            let body = Array(buffer[0..<received])
            // Stale datagrams (previous reqId / wrong opcode) must not abort the
            // wait: keep listening until the deadline.
            guard matchesHeader(body, op: op, reqId: reqId) else { continue }
            return try MthProtocol.parse(body, expecting: op, reqId: reqId)
        }
        throw TcpSocketError.timeout
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    private func matchesHeader(_ bytes: [UInt8], op: UInt8, reqId: UInt32) -> Bool {
        guard bytes.count >= MthProtocol.headerSize else { return false }
        let magic = UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        guard magic == MthProtocol.magic, bytes[4] == MthProtocol.version, bytes[5] == (op | 0x80) else {
            return false
        }
        let actual = UInt32(bytes[8])
            | (UInt32(bytes[9]) << 8)
            | (UInt32(bytes[10]) << 16)
            | (UInt32(bytes[11]) << 24)
        return actual == reqId
    }

    private func applyReceiveTimeout(_ timeout: TimeInterval) {
        guard fd >= 0 else { return }
        let microseconds = max(1, Int(timeout * 1_000_000))
        var value = timeval(tv_sec: microseconds / 1_000_000, tv_usec: Int32(microseconds % 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// One TCP stream or UDP socket plus the retry policy of the original client:
/// flash ops get a 20 s TCP timeout and 4 s x 5 UDP attempts, everything else
/// 3 s TCP / 0.75 s x 5 UDP.
final class MthSession {
    private let transport: MthTransport
    private let nextId: () -> UInt32
    private let isCancelled: () -> Bool
    private var cachedHello: MthProtocol.Response?

    init(
        transport: MthTransport,
        hello: MthProtocol.Response?,
        nextId: @escaping () -> UInt32,
        isCancelled: @escaping () -> Bool
    ) {
        self.transport = transport
        self.cachedHello = hello
        self.nextId = nextId
        self.isCancelled = isCancelled
    }

    var label: String { transport.label }
    var isStream: Bool { transport.isStream }

    func rpc(
        op: UInt8,
        slot: UInt8 = 0,
        offset: Int32 = 0,
        length: Int32 = 0,
        crc32: UInt32 = 0,
        payload: [UInt8] = [],
        reqId explicitReqId: UInt32? = nil
    ) throws -> MthProtocol.Response {
        if op == MthProtocol.opHello, let cached = cachedHello {
            cachedHello = nil
            return cached
        }
        let reqId = explicitReqId ?? nextId()
        let packet = MthProtocol.packet(
            op: op,
            slot: slot,
            reqId: reqId,
            offset: offset,
            length: length,
            crc32: crc32,
            payload: payload
        )
        let isFlash = MthProtocol.flashOps.contains(op)
        if transport.isStream {
            return try transport.exchange(
                packet: packet,
                op: op,
                reqId: reqId,
                timeout: isFlash ? 20 : 3
            )
        }
        let attempts = 5
        let perAttempt: TimeInterval = isFlash ? 4.0 : 0.75
        var lastError: Error = TcpSocketError.timeout
        for _ in 0..<attempts {
            if isCancelled() { throw TftFlashFailure(text: "已取消主题操作") }
            do {
                return try transport.exchange(
                    packet: packet,
                    op: op,
                    reqId: reqId,
                    timeout: perAttempt
                )
            } catch let status as MthProtocol.MthStatusError {
                // A protocol-level rejection is final; only transport timeouts
                // are worth another datagram.
                throw status
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func close() { transport.close() }
}

/// Theme catalog / upload / activation / `/data` file management over MTH1.
final class MthClient {
    struct CatalogSnapshot {
        let catalog: MthProtocol.Catalog
        let fsStat: MthProtocol.FsStat?
        let maxThemeBytes: Int
        let transport: String
    }

    private let queue = DispatchQueue(label: "ninebot.tft.mth")
    private let lock = NSLock()
    private var cancelled = false
    private var requestId: UInt32 = 100

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func reset() {
        lock.lock(); cancelled = false; lock.unlock()
    }

    private func nextRequestId() -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        requestId &+= 1
        return requestId
    }

    // MARK: - Public operations

    func queryCatalog(
        host: String,
        includeFsStat: Bool,
        completion: @escaping (Result<CatalogSnapshot, Error>) -> Void
    ) {
        reset()
        queue.async {
            do {
                let snapshot = try self.fetchSnapshot(host: host, includeFsStat: includeFsStat)
                DispatchQueue.main.async { completion(.success(snapshot)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func fsStat(
        host: String,
        clean: Bool,
        completion: @escaping (Result<MthProtocol.FsStat?, Error>) -> Void
    ) {
        reset()
        queue.async {
            do {
                let session = try self.openSession(host: host)
                defer { session.close() }
                let response = try session.rpc(
                    op: MthProtocol.opFsStat,
                    slot: clean ? MthProtocol.fsStatCleanSlot : 0
                )
                let stat = try MthProtocol.parseFsStat(response)
                DispatchQueue.main.async { completion(.success(stat)) }
            } catch let status as MthProtocol.MthStatusError where status.status == 1 {
                if clean {
                    let text = "当前车机固件不支持 /data 容量与残留清理接口，请先在「固件刷写」升级到最新 mios-tft 固件"
                    DispatchQueue.main.async { completion(.failure(ThemePackageError.invalid(text))) }
                } else {
                    DispatchQueue.main.async { completion(.success(nil)) }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func listDir(
        host: String,
        path: String,
        completion: @escaping (Result<[MthProtocol.FsEntry], Error>) -> Void
    ) {
        reset()
        queue.async {
            do {
                let normalized = try MthProtocol.normalizeDataPath(path, allowRoot: true)
                let entries = try self.fetchDirectory(host: host, path: normalized)
                DispatchQueue.main.async { completion(.success(entries)) }
            } catch let status as MthProtocol.MthStatusError where status.status == 1 {
                let text = "无法打开目录（路径不存在，或车机固件尚未升级到支持 /data 文件管理的版本）"
                DispatchQueue.main.async { completion(.failure(ThemePackageError.invalid(text))) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func deleteEntry(
        host: String,
        path: String,
        allowSystemDanger: Bool,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        reset()
        queue.async {
            do {
                let normalized = try MthProtocol.normalizeDataPath(path, allowRoot: false)
                guard normalized != "/data/mios" else {
                    throw ThemePackageError.invalid("禁止删除 /data/mios 主题根目录")
                }
                let session = try self.openSession(host: host)
                defer { session.close() }
                let response = try session.rpc(
                    op: MthProtocol.opFsDelete,
                    slot: allowSystemDanger ? MthProtocol.fsDeleteSystemToken : 0,
                    payload: MthProtocol.cStringBytes(normalized)
                )
                let freed = max(0, Int(response.offset))
                DispatchQueue.main.async { completion(.success(freed)) }
            } catch let status as MthProtocol.MthStatusError where status.status == 1 {
                let text = "车机拒绝删除（使用中的 MiOS 槽位/目录文件受防呆保护，或文件已不存在）"
                DispatchQueue.main.async { completion(.failure(ThemePackageError.invalid(text))) }
            } catch let status as MthProtocol.MthStatusError where status.status == 4 {
                let text = "删除失败（文件夹只能删空的；否则为 /data 分区读写错误）"
                DispatchQueue.main.async { completion(.failure(ThemePackageError.invalid(text))) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func uploadTheme(
        host: String,
        package: ThemePackage,
        activate: Bool,
        progress: @escaping (_ offset: Int, _ total: Int, _ stage: String) -> Void,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        reset()
        queue.async {
            do {
                let activeSlot = try self.runUpload(
                    host: host,
                    package: package,
                    activate: activate,
                    progress: progress
                )
                DispatchQueue.main.async { completion(.success(activeSlot)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func selectTheme(
        host: String,
        slot: Int,
        expectedSeq: UInt32,
        expectedSlotCRC: UInt32,
        enforceIdentity: Bool,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        reset()
        queue.async {
            var seq = expectedSeq
            var lastError: Error = ThemePackageError.invalid("切换主题失败")
            for attempt in 0..<2 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.15) }
                do {
                    let session = try self.openSession(host: host)
                    defer { session.close() }
                    let response = try session.rpc(
                        op: MthProtocol.opSelect,
                        slot: UInt8(slot & 0xFF),
                        offset: enforceIdentity ? Int32(bitPattern: seq) : 0,
                        length: enforceIdentity ? 1 : 0,
                        crc32: enforceIdentity ? expectedSlotCRC : 0
                    )
                    let active = Int(response.slot)
                    DispatchQueue.main.async { completion(.success(active)) }
                    return
                } catch let status as MthProtocol.MthStatusError where status.status == 1 && enforceIdentity && attempt == 0 {
                    lastError = status
                    guard let snapshot = try? self.fetchSnapshot(host: host, includeFsStat: false),
                          slot < snapshot.catalog.slots.count,
                          snapshot.catalog.slots[slot].used,
                          snapshot.catalog.slots[slot].crc32 == expectedSlotCRC else {
                        DispatchQueue.main.async { completion(.failure(status)) }
                        return
                    }
                    seq = snapshot.catalog.sequence
                } catch {
                    lastError = error
                    if let active = self.reconcileSelected(
                        host: host,
                        slot: slot,
                        expectedCRC: expectedSlotCRC,
                        enforce: enforceIdentity
                    ) {
                        DispatchQueue.main.async { completion(.success(active)) }
                        return
                    }
                    break
                }
            }
            DispatchQueue.main.async { completion(.failure(lastError)) }
        }
    }

    func deleteTheme(
        host: String,
        slot: Int,
        expectedSeq: UInt32,
        expectedSlotCRC: UInt32,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        reset()
        queue.async {
            var seq = expectedSeq
            var lastError: Error = ThemePackageError.invalid("删除主题失败")
            for attempt in 0..<2 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.15) }
                do {
                    let session = try self.openSession(host: host)
                    defer { session.close() }
                    _ = try session.rpc(
                        op: MthProtocol.opDelete,
                        slot: UInt8(slot & 0xFF),
                        offset: Int32(bitPattern: seq),
                        length: 1,
                        crc32: expectedSlotCRC
                    )
                    DispatchQueue.main.async { completion(.success(())) }
                    return
                } catch let status as MthProtocol.MthStatusError where status.status == 1 && attempt == 0 {
                    lastError = status
                    guard let snapshot = try? self.fetchSnapshot(host: host, includeFsStat: false),
                          slot < snapshot.catalog.slots.count,
                          snapshot.catalog.slots[slot].used,
                          snapshot.catalog.slots[slot].crc32 == expectedSlotCRC else {
                        DispatchQueue.main.async { completion(.failure(status)) }
                        return
                    }
                    seq = snapshot.catalog.sequence
                } catch {
                    lastError = error
                    break
                }
            }
            DispatchQueue.main.async { completion(.failure(lastError)) }
        }
    }

    // MARK: - Upload state machine

    private final class UploadCursor {
        var slot = -1
        var offset = 0
        var restarts = 0
        var commitRequestId: UInt32 = 0
    }

    private enum UploadSignal: Error {
        case restart
        case reconnect(Error)
    }

    /// Transport failures become `reconnect` so the upload resumes from the
    /// last confirmed offset; cluster status replies stay as-is.
    private func rpcOrReconnect(
        _ session: MthSession,
        op: UInt8,
        slot: UInt8 = 0,
        offset: Int32 = 0,
        length: Int32 = 0,
        crc32: UInt32 = 0,
        payload: [UInt8] = [],
        reqId: UInt32? = nil
    ) throws -> MthProtocol.Response {
        do {
            return try session.rpc(
                op: op,
                slot: slot,
                offset: offset,
                length: length,
                crc32: crc32,
                payload: payload,
                reqId: reqId
            )
        } catch let status as MthProtocol.MthStatusError {
            throw status
        } catch {
            throw UploadSignal.reconnect(error)
        }
    }

    private func runUpload(
        host: String,
        package: ThemePackage,
        activate: Bool,
        progress: @escaping (_ offset: Int, _ total: Int, _ stage: String) -> Void
    ) throws -> Int {
        let cursor = UploadCursor()
        var reconnects = 0
        var session = try openSession(host: host)
        while true {
            do {
                let activeSlot = try upload(
                    on: session,
                    cursor: cursor,
                    host: host,
                    package: package,
                    activate: activate,
                    progress: progress
                )
                session.close()
                return activeSlot
            } catch UploadSignal.restart {
                report(progress, cursor.offset, package.totalBytes, "车机重置了上传会话，重新对齐槽位（\(cursor.restarts)/2）…")
                continue
            } catch UploadSignal.reconnect(let underlying) {
                session.close()
                reconnects += 1
                guard reconnects <= 6 else { throw underlying }
                if isCancelled { throw TftFlashFailure(text: "已取消主题上传") }
                report(progress, cursor.offset, package.totalBytes, "链路波动，自动断点续传（\(reconnects)/6）…")
                Thread.sleep(forTimeInterval: 0.15)
                session = try openSession(host: host)
            } catch {
                session.close()
                throw error
            }
        }
    }

    private func upload(
        on session: MthSession,
        cursor: UploadCursor,
        host: String,
        package: ThemePackage,
        activate: Bool,
        progress: @escaping (_ offset: Int, _ total: Int, _ stage: String) -> Void
    ) throws -> Int {
        let total = package.totalBytes
        if cursor.slot < 0 {
            let hello = try rpcOrReconnect(session, op: MthProtocol.opHello)
            let limits = try MthProtocol.parseHello(hello)
            if limits.maxThemeBytes > 0, total > limits.maxThemeBytes {
                throw ThemePackageError.invalid("主题包超过车机上限（\(total) > \(limits.maxThemeBytes) B）")
            }
            report(progress, 0, total, "分配 /data/mios 槽位…（\(session.label)）")
            let begin = try rpcOrReconnect(
                session,
                op: MthProtocol.opBegin,
                slot: activate ? 1 : 0,
                length: Int32(total),
                crc32: package.fullCRC32,
                payload: package.slugBytes20
            )
            let allocated = Int(begin.slot)
            guard allocated < MthProtocol.maxSlots else {
                throw ThemePackageError.invalid("车机分配槽位异常：slot=\(allocated)")
            }
            cursor.slot = allocated
            cursor.offset = 0
        }
        let slot = cursor.slot

        while cursor.offset < total {
            if isCancelled { throw TftFlashFailure(text: "已取消主题上传") }
            let offset = cursor.offset
            let length = min(MthProtocol.chunkBytes, total - offset)
            let chunk = Array(package.data[offset..<(offset + length)])
            var crcRetries = 0
            while true {
                let response: MthProtocol.Response
                do {
                    response = try rpcOrReconnect(
                        session,
                        op: MthProtocol.opData,
                        slot: UInt8(slot),
                        offset: Int32(offset),
                        length: Int32(length),
                        crc32: CRC32.checksum(chunk),
                        payload: chunk
                    )
                } catch let status as MthProtocol.MthStatusError {
                    if status.status == 5, crcRetries < 5 {
                        crcRetries += 1
                        continue
                    }
                    if status.status == 1, Int(status.slot) == slot, cursor.restarts < 2 {
                        cursor.restarts += 1
                        cursor.slot = -1
                        cursor.offset = 0
                        throw UploadSignal.restart
                    }
                    throw status
                }
                guard Int(response.slot) == slot else {
                    throw ThemePackageError.invalid("分片确认槽位不一致（\(response.slot) != \(slot)）")
                }
                let next = Int(response.offset)
                guard next > offset, next <= total else {
                    throw ThemePackageError.invalid("分片确认偏移异常（\(next)）")
                }
                cursor.offset = next
                break
            }
            report(
                progress,
                cursor.offset,
                total,
                "上传主题「\(package.title)」到槽位 #\(slot)（\(session.label)）"
            )
        }

        report(progress, total, total, "写入 Flash 并校验整包 CRC32…")
        if cursor.commitRequestId == 0 { cursor.commitRequestId = nextRequestId() }
        let commit: MthProtocol.Response
        do {
            commit = try rpcOrReconnect(
                session,
                op: MthProtocol.opCommit,
                slot: UInt8(slot),
                crc32: package.fullCRC32,
                reqId: cursor.commitRequestId
            )
        } catch let status as MthProtocol.MthStatusError {
            throw status
        } catch {
            if isCancelled { throw TftFlashFailure(text: "已取消主题上传") }
            if let active = try? reconcileCommittedSlot(
                host: host,
                slot: slot,
                package: package,
                requireActive: activate
            ) {
                return active
            }
            throw ThemePackageError.invalid("提交结果待确认（槽位 #\(slot)），请刷新主题列表核对")
        }
        let installed = Int(commit.offset)
        guard installed == slot else {
            throw ThemePackageError.invalid(
                "车机提交槽位不一致（期望 #\(slot)，installed #\(installed)，active #\(Int(commit.slot))）"
            )
        }
        return Int(commit.slot)
    }

    // MARK: - Catalog / FS helpers

    private func fetchSnapshot(
        host: String,
        includeFsStat: Bool = false
    ) throws -> CatalogSnapshot {
        let session = try openSession(host: host)
        defer { session.close() }
        let hello = try session.rpc(op: MthProtocol.opHello)
        let limits = try MthProtocol.parseHello(hello)
        let list = try catalogResponse(host: host, session: session)
        let catalog = try MthProtocol.parseCatalog(list)
        var stat: MthProtocol.FsStat?
        if includeFsStat, let response = try? session.rpc(op: MthProtocol.opFsStat) {
            stat = try? MthProtocol.parseFsStat(response)
        }
        return CatalogSnapshot(
            catalog: catalog,
            fsStat: stat,
            maxThemeBytes: limits.maxThemeBytes,
            transport: session.label
        )
    }

    /// UDP datagrams only carry 256 payload bytes, so a 512-byte directory is
    /// two pages; TCP returns it whole.
    private func catalogResponse(host: String, session: MthSession) throws -> MthProtocol.Response {
        do {
            return try fetchCatalogPage(session)
        } catch {
            guard !session.isStream else { throw error }
            let fallback = try openSession(host: host, preferTcp: true)
            defer { fallback.close() }
            guard fallback.isStream else { throw error }
            return try fallback.rpc(op: MthProtocol.opList)
        }
    }

    private func fetchCatalogPage(_ session: MthSession) throws -> MthProtocol.Response {
        if session.isStream {
            return try session.rpc(op: MthProtocol.opList)
        }
        var lastError: Error = ThemePackageError.invalid("读取车机目录失败")
        for _ in 0..<3 {
            do {
                let page0 = try session.rpc(op: MthProtocol.opList, offset: 0, length: 4)
                if page0.length >= 512, page0.payload.count >= 512 { return page0 }
                let page1 = try session.rpc(op: MthProtocol.opList, offset: 4, length: 4)
                return try MthProtocol.mergeCatalogPages(page0, page1)
            } catch let status as MthProtocol.MthStatusError {
                throw status
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func fetchDirectory(host: String, path: String) throws -> [MthProtocol.FsEntry] {
        let session = try openSession(host: host)
        defer { session.close() }
        let payload = MthProtocol.cStringBytes(path)
        var entries: [MthProtocol.FsEntry] = []
        var startIndex = 0
        for _ in 0..<64 {
            if isCancelled { throw TftFlashFailure(text: "已取消主题操作") }
            let response = try session.rpc(
                op: MthProtocol.opFsList,
                offset: Int32(startIndex),
                length: 4,
                payload: payload
            )
            let page = try MthProtocol.parseFsPage(response, dirPath: path)
            entries.append(contentsOf: page.entries)
            let count = Int(response.offset)
            if count == 0 || !page.hasMore { break }
            startIndex += count
        }
        return entries.sorted { left, right in
            if left.isDir != right.isDir { return left.isDir }
            if left.isDir {
                let leftMios = left.path == "/data/mios"
                let rightMios = right.path == "/data/mios"
                if leftMios != rightMios { return leftMios }
            }
            return left.name.caseInsensitiveCompare(right.name) == .orderedAscending
        }
    }

    /// COMMIT answers can be lost (20 s timeout / IO error). Confirm through
    /// LIST instead of blindly retrying the commit.
    private func reconcileCommittedSlot(
        host: String,
        slot: Int,
        package: ThemePackage,
        requireActive: Bool
    ) throws -> Int? {
        for attempt in 0..<2 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.12) }
            if isCancelled { return nil }
            guard let snapshot = try? fetchSnapshot(host: host) else { continue }
            let catalog = snapshot.catalog
            guard slot < catalog.slots.count else { continue }
            let entry = catalog.slots[slot]
            if entry.used,
               entry.size == package.totalBytes,
               entry.crc32 == package.fullCRC32,
               entry.slug == package.slug,
               !requireActive || catalog.activeSlot == slot {
                return catalog.activeSlot
            }
        }
        return nil
    }

    private func reconcileSelected(
        host: String,
        slot: Int,
        expectedCRC: UInt32,
        enforce: Bool
    ) -> Int? {
        for attempt in 0..<2 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.12) }
            if isCancelled { return nil }
            guard let snapshot = try? fetchSnapshot(host: host) else { continue }
            let catalog = snapshot.catalog
            guard catalog.activeSlot == slot else { continue }
            if slot == Int(MthProtocol.builtinSlot) { return catalog.activeSlot }
            guard slot >= 0, slot < catalog.slots.count else { continue }
            let entry = catalog.slots[slot]
            if entry.used, !enforce || entry.crc32 == expectedCRC {
                return catalog.activeSlot
            }
        }
        return nil
    }

    // MARK: - Session helpers

    /// UDP first (the cluster answers datagrams even while its TCP stack is
    /// busy flashing), then TCP. The HELLO reply is cached in the session.
    private func openSession(host: String, preferTcp: Bool = false) throws -> MthSession {
        let target = host.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else {
            throw ThemePackageError.invalid("请先填写车机 Wi-Fi IP")
        }
        if !preferTcp, let opened = try? probeUdp(target) {
            return opened
        }
        if let tcp = try? openTcp(target) {
            return tcp
        }
        if preferTcp, let opened = try? probeUdp(target) {
            return opened
        }
        if let probe = try? TcpSocket(host: target, port: MthProtocol.otaPort, timeout: 1.2) {
            probe.close()
            throw ThemePackageError.invalid(
                "TCP 16868 可达但 16869 无响应，请确认车机已刷入支持 MTH1 的 mios-tft 固件并停留在主仪表界面"
            )
        }
        throw ThemePackageError.invalid(
            "连接车机 \(target):16869 失败（TCP/UDP 均无响应）。请确认手机已加入仪表热点、IP 填写正确"
        )
    }

    private func probeUdp(_ host: String) throws -> MthSession {
        let udp = try MthUdpTransport(host: host)
        let reqId = nextRequestId()
        let packet = MthProtocol.packet(op: MthProtocol.opHello, reqId: reqId)
        for _ in 0..<2 {
            if let hello = try? udp.exchange(packet: packet, op: MthProtocol.opHello, reqId: reqId, timeout: 0.6) {
                return MthSession(
                    transport: udp,
                    hello: hello,
                    nextId: { [weak self] in self?.nextRequestId() ?? 0 },
                    isCancelled: { [weak self] in self?.isCancelled ?? true }
                )
            }
        }
        udp.close()
        throw TcpSocketError.timeout
    }

    private func openTcp(_ host: String) throws -> MthSession {
        let tcp = try MthTcpTransport(host: host, timeout: 2.5)
        let reqId = nextRequestId()
        do {
            let hello = try tcp.exchange(
                packet: MthProtocol.packet(op: MthProtocol.opHello, reqId: reqId),
                op: MthProtocol.opHello,
                reqId: reqId,
                timeout: 3
            )
            return MthSession(
                transport: tcp,
                hello: hello,
                nextId: { [weak self] in self?.nextRequestId() ?? 0 },
                isCancelled: { [weak self] in self?.isCancelled ?? true }
            )
        } catch {
            tcp.close()
            throw error
        }
    }

    private func report(
        _ progress: @escaping (_ offset: Int, _ total: Int, _ stage: String) -> Void,
        _ offset: Int,
        _ total: Int,
        _ stage: String
    ) {
        DispatchQueue.main.async { progress(offset, total, stage) }
    }
}
