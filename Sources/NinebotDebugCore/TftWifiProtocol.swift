import Foundation

/// Wire protocol of the TFT Wi-Fi OTA channel (TCP 16868), reverse engineered
/// from `com.mios.flasher.WifiTftOtaClient`.
///
/// Frame layout: `5A A5 <len> 3E <dst> <cmd> <index> <payload...> <ckLo> <ckHi>`
/// where `<len>` is the payload length and the trailing checksum is the 16-bit
/// one's complement of the byte sum starting at `<len>`.
///
/// IAP commands: BEGIN 7 (size + MD5), WRITE 8 (128-byte chunk), CRC 9
/// (one's-complement sum), RESET 10. Acknowledge commands are 7...11 and carry
/// the status byte in the frame's `index` field.
public enum TftWifiProtocol {
    public static let tftBoard: UInt8 = 0x23
    public static let srcApp: UInt8 = 0x3E

    public static let cmdBegin: UInt8 = 7
    public static let cmdWrite: UInt8 = 8
    public static let cmdCRC: UInt8 = 9
    public static let cmdReset: UInt8 = 10
    public static let cmdAck: UInt8 = 11

    public static let defaultPort = 16868
    public static let chunkSize = 128
    public static let maxPayload = 128

    /// One's complement of the byte sum: used both for the IAP CRC payload and
    /// for the frame checksum (16-bit truncated).
    public static func checksum16(_ bytes: [UInt8], start: Int, endExclusive: Int) -> Int {
        var sum = 0
        var index = start
        while index < endExclusive && index < bytes.count {
            sum = (sum + Int(bytes[index])) & 0xFFFF
            index += 1
        }
        return (~sum) & 0xFFFF
    }

    public static func frame(
        dst: UInt8 = tftBoard,
        cmd: UInt8,
        index: UInt8,
        payload: [UInt8]
    ) -> [UInt8] {
        precondition(payload.count <= maxPayload, "Wi-Fi OTA payload exceeds 128 bytes")
        var frame: [UInt8] = [
            0x5A, 0xA5, UInt8(payload.count), srcApp, dst, cmd, index
        ]
        frame.append(contentsOf: payload)
        let checksum = checksum16(frame, start: 2, endExclusive: payload.count + 7)
        frame.append(UInt8(checksum & 0xFF))
        frame.append(UInt8((checksum >> 8) & 0xFF))
        return frame
    }

    public struct Ack {
        public let src: UInt8
        public let dst: UInt8
        public let cmd: UInt8
        /// The frame `index` field doubles as the status byte in responses.
        public let status: UInt8
        public let payload: [UInt8]

        public var isIap: Bool { cmd >= TftWifiProtocol.cmdBegin && cmd <= TftWifiProtocol.cmdAck }
        public var isSuccess: Bool { status == 0 }
    }

    /// Pops every complete, checksum-valid frame from a byte stream buffer.
    public static func popFrames(from buffer: inout [UInt8]) -> [Ack] {
        var acknowledgements: [Ack] = []
        var position = 0
        let total = buffer.count
        while position + 2 < total {
            guard buffer[position] == 0x5A, buffer[position + 1] == 0xA5 else {
                position += 1
                continue
            }
            guard position + 3 <= total else { break }
            let payloadLength = Int(buffer[position + 2])
            guard payloadLength <= 240 else {
                position += 1
                continue
            }
            let frameLength = payloadLength + 9
            guard position + frameLength <= total else { break }
            let expected = checksum16(buffer, start: position + 2, endExclusive: position + 7 + payloadLength)
            let actual = Int(buffer[position + 7 + payloadLength])
                | (Int(buffer[position + 8 + payloadLength]) << 8)
            guard expected == actual else {
                position += 1
                continue
            }
            let ack = Ack(
                src: buffer[position + 3],
                dst: buffer[position + 4],
                cmd: buffer[position + 5],
                status: buffer[position + 6],
                payload: Array(buffer[(position + 7)..<(position + 7 + payloadLength)])
            )
            acknowledgements.append(ack)
            position += frameLength
        }
        if position > 0 {
            buffer.removeFirst(position)
        }
        return acknowledgements
    }

    public static func statusText(_ status: UInt8) -> String {
        switch status {
        case 0: return "成功"
        case 1: return "固件体积超限或参数错误"
        case 4: return "OTA 未处于就绪状态，请重试"
        case 5: return "包序不连续"
        case 6: return "CRC 校验失败"
        case 7: return "固件 D2X5 头部格式校验未通过"
        case 8: return "整包 MD5 校验失败，车机已自动删除临时包"
        case 9: return "车速必须为 0 且车机处于静止状态"
        case 11: return "设备拒绝进入 OTA 模式"
        default: return "未知状态"
        }
    }
}
