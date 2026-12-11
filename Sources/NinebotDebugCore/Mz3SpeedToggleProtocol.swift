import Foundation

/// MZ3 30 可控速度显示开关（DIS 寄存器 0xFE）。
/// 上电默认不解锁；0x5A01 开启真实速度显示，0x5A00 恢复原厂 25 km/h 表显，掉电保持。
public enum Mz3SpeedToggleProtocol {
    public static let register: UInt8 = 0xFE
    public static let unlockMagic: UInt16 = 0x5A01
    public static let lockMagic: UInt16 = 0x5A00

    static let boardID: UInt8 = 0x01
    static let btID: UInt8 = 0x3E
    static let cmdRead: UInt8 = 0x01
    static let cmdWrite: UInt8 = 0x02
    static let cmdReadAck: UInt8 = 0x04
    static let cmdWriteAck: UInt8 = 0x05

    public struct State: Equatable {
        public let unlocked: Bool
        public let rawValue: UInt16

        public init(unlocked: Bool, rawValue: UInt16) {
            self.unlocked = unlocked
            self.rawValue = rawValue
        }
    }

    public static func readRequest() -> [UInt8] {
        frame(cmd: cmdRead, data: [0x02])
    }

    public static func writeRequest(unlock: Bool) -> [UInt8] {
        let magic = unlock ? unlockMagic : lockMagic
        return frame(cmd: cmdWrite, data: [UInt8(magic & 0xFF), UInt8(magic >> 8)])
    }

    /// 应答帧顺序为 [板 ID, 蓝牙 ID, 命令, 索引]，与请求帧相反。
    public static func isReadReply(_ value: [UInt8]?) -> Bool {
        guard let value, value.count >= 9 else { return false }
        return value[0] == 0x5A && value[1] == 0xA5
            && value[3] == boardID && value[4] == btID
            && value[5] == cmdReadAck && value[6] == register
    }

    public static func isWriteAck(_ value: [UInt8]?) -> Bool {
        guard let value, value.count >= 7 else { return false }
        guard value[3] == boardID, value[4] == btID, value[5] == cmdWriteAck else {
            return false
        }
        if value[6] == register { return true }
        if value.count >= 8, value[7] == register { return true }
        return value.count == 7 && value[6] == 0
    }

    public static func readState(_ value: [UInt8]) throws -> State {
        guard isReadReply(value) else {
            throw FrameError.invalidToggleReply
        }
        let raw = UInt16(value[7]) | UInt16(value[8]) << 8
        return State(unlocked: raw == unlockMagic, rawValue: raw)
    }

    public enum FrameError: Error, LocalizedError {
        case invalidToggleReply

        public var errorDescription: String? {
            switch self {
            case .invalidToggleReply: return "DIS[0xFE] 回执格式无效"
            }
        }
    }

    private static func frame(cmd: UInt8, data: [UInt8]) -> [UInt8] {
        [0x5A, 0xA5, UInt8(data.count), btID, boardID, cmd, register] + data
    }
}
