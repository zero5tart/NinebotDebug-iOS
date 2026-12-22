import Foundation
import Darwin
import NinebotDebugCore

/// Transport abstraction for the MTH1 theme service: TCP 16869 first (length
/// prefixed), UDP 16869 as the fallback the upstream tool switched to.
protocol MthTransport: AnyObject {
    var label: String { get }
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
            }
        }
        return Array(output.prefix(count))
    }
}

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

    func exchange(
        packet: [UInt8],
        op: UInt8,
        reqId: UInt32,
        timeout: TimeInterval
    ) throws -> MthProtocol.Response {
        let attempts = 4
        var lastError: Error = TcpSocketError.timeout
        for _ in 0..<attempts {
            let sent = withUnsafePointer(to: &target) { pointer -> Int in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    sendto(fd, packet, packet.count, 0, address, targetLength)
                }
            }
            guard sent == packet.count else { continue }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                applyReceiveTimeout(min(0.4, max(0.05, deadline.timeIntervalSinceNow)))
                var buffer = [UInt8](repeating: 0, count: 1200)
                let received = recv(fd, &buffer, buffer.count, 0)
                guard received >= MthProtocol.headerSize else { continue }
                let body = Array(buffer[0..<received])
                do {
                    return try MthProtocol.parse(body, expecting: op, reqId: reqId)
                } catch {
                    lastError = error
                }
            }
        }
        throw lastError
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    private func applyReceiveTimeout(_ timeout: TimeInterval) {
        guard fd >= 0 else { return }
        let microseconds = max(1, Int(timeout * 1_000_000))
        var value = timeval(tv_sec: microseconds / 1_000_000, tv_usec: Int32(microseconds % 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// Theme catalog / upload / activation over the cluster's MTH1 service.
final class MthClient {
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

    private func nextRequestId() -> UInt32 {
        lock.lock(); defer { lock.unlock() }
        requestId &+= 1
        return requestId
    }

    // MARK: - Public operations

    func queryCatalog(
        host: String,
        completion: @escaping (Result<MthProtocol.Catalog, Error>) -> Void
    ) {
        lock.lock(); cancelled = false; lock.unlock()
        queue.async {
            do {
                let transport = try self.open(host: host)
                defer { transport.close() }
                _ = try self.exchange(transport, op: MthProtocol.opHello, timeout: 3)
                let list = try self.exchange(transport, op: MthProtocol.opList, timeout: 4)
                let catalog = try MthProtocol.parseCatalog(list)
                DispatchQueue.main.async { completion(.success(catalog)) }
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
        lock.lock(); cancelled = false; lock.unlock()
        queue.async {
            do {
                let transport = try self.open(host: host)
                defer { transport.close() }

                let hello = try self.exchange(transport, op: MthProtocol.opHello, timeout: 3)
                let limits = try MthProtocol.parseHello(hello)
                guard package.totalBytes <= limits.maxThemeBytes else {
                    throw ThemePackageError.invalid("主题包超过车机上限（\(package.totalBytes) > \(limits.maxThemeBytes) B）")
                }
                DispatchQueue.main.async { progress(0, package.totalBytes, "分配 /data/mios 槽位…") }

                let begin = try self.exchange(
                    transport,
                    op: MthProtocol.opBegin,
                    slot: activate ? 1 : 0,
                    length: Int32(package.totalBytes),
                    crc32: package.fullCRC32,
                    payload: package.slugBytes20,
                    timeout: 6
                )
                let slot = Int(begin.slot)
                guard slot < MthProtocol.maxSlots else {
                    throw ThemePackageError.invalid("车机分配槽位异常：slot=\(slot)")
                }

                var offset = 0
                while offset < package.totalBytes {
                    if self.isCancelled { throw TftFlashFailure(text: "已取消主题上传") }
                    let length = min(MthProtocol.chunkBytes, package.totalBytes - offset)
                    let chunk = Array(package.data[offset..<(offset + length)])
                    let response = try self.exchange(
                        transport,
                        op: MthProtocol.opData,
                        slot: UInt8(slot),
                        offset: Int32(offset),
                        length: Int32(length),
                        crc32: CRC32.checksum(chunk),
                        payload: chunk,
                        timeout: 14
                    )
                    let next = response.offset > Int32(offset) ? Int(response.offset) : offset + length
                    offset = min(max(next, offset + 1), package.totalBytes)
                    let completed = offset
                    let total = package.totalBytes
                    DispatchQueue.main.async {
                        progress(completed, total, "上传主题「\(package.title)」到槽位 #\(slot)（\(transport.label)）")
                    }
                }

                DispatchQueue.main.async { progress(package.totalBytes, package.totalBytes, "写入 Flash 并校验整包 CRC32…") }
                let commit = try self.exchange(
                    transport,
                    op: MthProtocol.opCommit,
                    slot: UInt8(slot),
                    timeout: 18
                )
                let active = activate ? Int(commit.offset) : Int(commit.slot)

                let list = try self.exchange(transport, op: MthProtocol.opList, timeout: 4)
                if let catalog = try? MthProtocol.parseCatalog(list),
                   !catalog.slots.contains(where: { $0.slot == slot && $0.used && $0.crc32 == package.fullCRC32 }) {
                    throw ThemePackageError.invalid("提交后目录中未出现该主题（槽位 #\(slot)）")
                }
                DispatchQueue.main.async { completion(.success(active)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func selectTheme(
        host: String,
        slot: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        lock.lock(); cancelled = false; lock.unlock()
        queue.async {
            do {
                let transport = try self.open(host: host)
                defer { transport.close() }
                _ = try self.exchange(transport, op: MthProtocol.opSelect, slot: UInt8(slot & 0xFF), timeout: 4)
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func deleteTheme(
        host: String,
        slot: Int,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        lock.lock(); cancelled = false; lock.unlock()
        queue.async {
            do {
                let transport = try self.open(host: host)
                defer { transport.close() }
                _ = try self.exchange(transport, op: MthProtocol.opDelete, slot: UInt8(slot & 0xFF), timeout: 4)
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    // MARK: - Session helpers

    private func open(host: String) throws -> MthTransport {
        if let tcp = try? MthTcpTransport(host: host, timeout: 2.5) {
            return tcp
        }
        return try MthUdpTransport(host: host)
    }

    private func exchange(
        _ transport: MthTransport,
        op: UInt8,
        slot: UInt8 = 0,
        offset: Int32 = 0,
        length: Int32 = 0,
        crc32: UInt32 = 0,
        payload: [UInt8] = [],
        timeout: TimeInterval
    ) throws -> MthProtocol.Response {
        let reqId = nextRequestId()
        let packet = MthProtocol.packet(
            op: op,
            slot: slot,
            reqId: reqId,
            offset: offset,
            length: length,
            crc32: crc32,
            payload: payload
        )
        return try transport.exchange(packet: packet, op: op, reqId: reqId, timeout: timeout)
    }
}
