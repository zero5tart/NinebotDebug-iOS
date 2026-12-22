import Foundation
import Darwin
import NinebotDebugCore

enum TcpSocketError: LocalizedError {
    case resolve(String)
    case connect(String)
    case closed
    case timeout
    case write

    var errorDescription: String? {
        switch self {
        case .resolve(let host): return "无法解析地址 \(host)"
        case .connect(let detail): return "无法连接 \(detail)"
        case .closed: return "车机关闭了 TCP 连接"
        case .timeout: return "等待车机应答超时"
        case .write: return "TCP 写入失败"
        }
    }
}

/// Minimal blocking TCP client (BSD sockets) so the OTA / MTH1 clients stay
/// straightforward sequential code like the Android implementation.
final class TcpSocket {
    private(set) var fd: Int32 = -1
    let host: String
    let port: Int

    init(host: String, port: Int, timeout: TimeInterval) throws {
        self.host = host
        self.port = port

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let head = info else {
            throw TcpSocketError.resolve(host)
        }
        defer { freeaddrinfo(head) }

        var lastError = "超时"
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let candidate = cursor {
            let descriptor = socket(candidate.pointee.ai_family, candidate.pointee.ai_socktype, candidate.pointee.ai_protocol)
            cursor = candidate.pointee.ai_next
            guard descriptor >= 0 else { continue }

            var on: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(descriptor, F_GETFL, 0)
            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)

            let result = connect(descriptor, candidate.pointee.ai_addr, candidate.pointee.ai_addrlen)
            var connected = result == 0
            if !connected, errno == EINPROGRESS {
                connected = Self.waitWritable(descriptor, timeout: timeout)
                if connected {
                    var code: Int32 = 0
                    var length = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &code, &length)
                    connected = code == 0
                    if !connected { lastError = String(cString: strerror(code)) }
                } else {
                    lastError = "连接超时"
                }
            } else if !connected {
                lastError = String(cString: strerror(errno))
            }

            if connected {
                _ = fcntl(descriptor, F_SETFL, flags)
                fd = descriptor
                return
            }
            Darwin.close(descriptor)
        }
        throw TcpSocketError.connect("\(host):\(port)（\(lastError)）")
    }

    func send(_ bytes: [UInt8]) throws {
        guard fd >= 0 else { throw TcpSocketError.closed }
        var sent = 0
        while sent < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                Darwin.send(fd, raw.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
            }
            if written > 0 {
                sent += written
                continue
            }
            if written < 0, errno == EINTR { continue }
            throw TcpSocketError.write
        }
    }

    /// Returns `nil` when the receive timeout elapses without data.
    func receive(timeout: TimeInterval, maxLength: Int = 4096) throws -> [UInt8]? {
        guard fd >= 0 else { throw TcpSocketError.closed }
        applyReceiveTimeout(timeout)
        var buffer = [UInt8](repeating: 0, count: maxLength)
        while true {
            let count = recv(fd, &buffer, maxLength, 0)
            if count > 0 { return Array(buffer[0..<count]) }
            if count == 0 { throw TcpSocketError.closed }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK { return nil }
            throw TcpSocketError.closed
        }
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }

    deinit { close() }

    private func applyReceiveTimeout(_ timeout: TimeInterval) {
        guard fd >= 0 else { return }
        let microseconds = max(1, Int(timeout * 1_000_000))
        var value = timeval(tv_sec: microseconds / 1_000_000, tv_usec: Int32(microseconds % 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &value, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func waitWritable(_ descriptor: Int32, timeout: TimeInterval) -> Bool {
        var writeSet = fd_set()
        fdZero(&writeSet)
        fdSet(descriptor, &writeSet)
        var timeoutValue = timeval(
            tv_sec: Int(timeout),
            tv_usec: Int32(max(0, (timeout - Double(Int(timeout))) * 1_000_000))
        )
        let result = select(descriptor + 1, nil, &writeSet, nil, &timeoutValue)
        return result > 0
    }

    private static func fdZero(_ set: inout fd_set) {
        withUnsafeMutablePointer(to: &set) { pointer in
            pointer.withMemoryRebound(to: Int32.self, capacity: 32) { words in
                for index in 0..<32 { words[index] = 0 }
            }
        }
    }

    private static func fdSet(_ descriptor: Int32, _ set: inout fd_set) {
        let index = Int(descriptor) / 32
        let bit = Int32(1 << (descriptor % 32))
        withUnsafeMutablePointer(to: &set.fds_bits) { pointer in
            pointer.withMemoryRebound(to: Int32.self, capacity: 32) { words in
                words[index] |= bit
            }
        }
    }
}

/// Firmware flashing over the cluster's Wi-Fi TCP 16868 IAP channel.
/// Mirrors `WifiTftOtaClient`: BEGIN → 128-byte WRITE batches → CRC → RESET.
final class WifiTftOtaClient {
    struct Listener {
        let onStage: (String) -> Void
        let onProgress: (_ percent: Int, _ packetIndex: Int, _ packetCount: Int, _ bytesPerSecond: Double) -> Void
    }

    private let queue = DispatchQueue(label: "ninebot.tft.wifi.ota")
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func resetCancel() {
        lock.lock(); cancelled = false; lock.unlock()
    }

    func testReachable(host: String, port: Int, completion: @escaping (Result<Double, Error>) -> Void) {
        queue.async {
            let started = Date()
            do {
                let socket = try TcpSocket(host: host, port: port, timeout: 2.2)
                socket.close()
                let milliseconds = max(1, Date().timeIntervalSince(started) * 1000)
                DispatchQueue.main.async { completion(.success(milliseconds)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func flash(
        host: String,
        port: Int,
        package: TftOtaPackage,
        listener: Listener,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        resetCancel()
        queue.async {
            do {
                try self.runFlash(host: host, port: port, package: package, listener: listener)
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func stage(_ listener: Listener, _ text: String) {
        DispatchQueue.main.async { listener.onStage(text) }
    }

    private func progress(_ listener: Listener, _ percent: Int, _ index: Int, _ total: Int, _ speed: Double) {
        DispatchQueue.main.async { listener.onProgress(percent, index, total, speed) }
    }

    private func runFlash(
        host: String,
        port: Int,
        package: TftOtaPackage,
        listener: Listener
    ) throws {
        let firmware = package.data
        let totalPackets = (firmware.count + TftWifiProtocol.chunkSize - 1) / TftWifiProtocol.chunkSize
        stage(listener, "正在连接车机 Wi-Fi OTA 端口 \(host):\(port) …")
        let socket = try TcpSocket(host: host, port: port, timeout: 2.2)
        defer { socket.close() }
        var reader = AckReader(socket: socket)

        var beginPayload = NinebotFrames.intLE(firmware.count)
        beginPayload.append(contentsOf: package.md5)
        try socket.send(TftWifiProtocol.frame(cmd: TftWifiProtocol.cmdBegin, index: 0, payload: beginPayload))
        stage(listener, String(
            format: "TCP 已连接，发送 BEGIN（size=%d B，MD5=%@…）",
            firmware.count, package.md5.prefix(6).map { String(format: "%02X", $0) }.joined()
        ))
        let beginAck = try reader.next(timeout: 15)
        guard beginAck.status == 0 else {
            throw TftFlashFailure(text: "TFT Wi-Fi BEGIN 被拒绝：\(TftWifiProtocol.statusText(beginAck.status))")
        }

        var batchCount = 1
        if beginAck.payload.count >= 3 {
            let value = NinebotFrames.readUnsignedShortLE(beginAck.payload, 1)
            batchCount = value > 0 ? value : 1
        }
        var startIndex = 0
        var resumeIndex = -1
        if beginAck.payload.count >= 7, (beginAck.payload[6] & 0x80) == 0 {
            resumeIndex = NinebotFrames.readIntLE(beginAck.payload, 3)
            if resumeIndex >= 0, resumeIndex < totalPackets { startIndex = resumeIndex + 1 }
        }
        stage(listener, "BEGIN 握手成功（batchAck=\(batchCount)，resume=\(resumeIndex)，共 \(totalPackets) 包），开始传输…")

        let startedAt = Date()
        var index = startIndex
        var retries = 0
        var lastPercent = -1
        var lastReport = Date.distantPast

        while index < totalPackets {
            if isCancelled { throw TftFlashFailure(text: "用户取消了刷机") }
            let offset = index * TftWifiProtocol.chunkSize
            let length = min(TftWifiProtocol.chunkSize, firmware.count - offset)
            let chunk = Array(firmware[offset..<(offset + length)])
            let indexField = batchCount > 0 ? UInt8(index % batchCount) : 0
            let needAck = batchCount <= 1
                || (index + 1) % batchCount == 0
                || index == totalPackets - 1
            try socket.send(TftWifiProtocol.frame(
                cmd: TftWifiProtocol.cmdWrite,
                index: indexField,
                payload: chunk
            ))
            if needAck {
                let ack = try reader.next(timeout: 15)
                if ack.status == 5, retries < 10 {
                    retries += 1
                    let acked = ack.payload.count >= 4 ? NinebotFrames.readIntLE(ack.payload, 0) : index
                    let next = (acked < -1 || acked >= totalPackets) ? 0 : acked + 1
                    stage(listener, "车机请求重传（\(retries)/10）：回退到第 \(next) 包（acked=\(acked)）")
                    index = next
                    continue
                }
                guard ack.status == 0 else {
                    throw TftFlashFailure(text: "TFT Wi-Fi WRITE 被拒绝：\(TftWifiProtocol.statusText(ack.status))（packet=\(index)）")
                }
                retries = 0
            }
            index += 1

            let percent = min(99, index * 100 / max(1, totalPackets))
            let now = Date()
            if percent != lastPercent || now.timeIntervalSince(lastReport) >= 0.2 || index == totalPackets {
                let elapsed = max(0.1, now.timeIntervalSince(startedAt))
                let sentBytes = Double((index - startIndex) * TftWifiProtocol.chunkSize)
                progress(listener, percent, index, totalPackets, sentBytes / elapsed)
                lastPercent = percent
                lastReport = now
            }
        }

        stage(listener, String(
            format: "%.2f MB 传输完成，等待车机校验 MD5 与 CRC (0x%08X)…",
            Double(firmware.count) / 1_048_576.0, UInt32(truncatingIfNeeded: package.iapCRC)
        ))
        try socket.send(TftWifiProtocol.frame(
            cmd: TftWifiProtocol.cmdCRC,
            index: 0,
            payload: NinebotFrames.crcBytes(package.iapCRC)
        ))
        let crcAck = try reader.next(timeout: 35)
        guard crcAck.status == 0 else {
            throw TftFlashFailure(text: "TFT Wi-Fi CRC 校验失败：\(TftWifiProtocol.statusText(crcAck.status))")
        }
        stage(listener, "MD5 与 CRC 双校验通过，发送 RESET 重启进入刷写…")
        try socket.send(TftWifiProtocol.frame(cmd: TftWifiProtocol.cmdReset, index: 0, payload: [0]))
        Thread.sleep(forTimeInterval: 0.6)
        progress(listener, 100, totalPackets, totalPackets, 0)
        stage(listener, "刷机指令已完成，请保持车辆通电，等待仪表写完 4 个分区并自动重启（约 30-60 秒）")
    }

    private struct AckReader {
        let socket: TcpSocket
        var buffer: [UInt8] = []

        mutating func next(timeout: TimeInterval) throws -> TftWifiProtocol.Ack {
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                let frames = TftWifiProtocol.popFrames(from: &buffer)
                if let ack = frames.first(where: { $0.isIap }) { return ack }
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 { throw TcpSocketError.timeout }
                if let chunk = try socket.receive(timeout: min(remaining, 2.0)) {
                    buffer.append(contentsOf: chunk)
                }
            }
        }
    }
}

/// Small helper so the UI can surface transport errors with a stable prefix.
struct TftFlashFailure: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}
