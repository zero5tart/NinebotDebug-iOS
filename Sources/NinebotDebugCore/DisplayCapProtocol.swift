import Foundation

/// MZMIX2024 DIS v14 TFT R4 的 25 km/h 数字显示上限开关（索引 0xF7）。
/// 开启后取消 25 km/h 显示上限；车辆重启后恢复关闭。
public enum DisplayCapProtocol {
    public static let index: UInt8 = 0xF7
    public static let version: UInt8 = 2
    public static let limitKmh: UInt8 = 25

    public static func readRequest() -> [UInt8] {
        frame([])
    }

    public static func setRequest(_ enabled: Bool) -> [UInt8] {
        frame([version, enabled ? 1 : 0, 0xA5])
    }

    public static func isReply(_ value: [UInt8]?) -> Bool {
        guard let value, value.count == 10 else { return false }
        return value[0] == 0x5A && value[1] == 0xA5
            && value[2] == 3 && value[3] == 0x01 && value[4] == 0x3E
            && value[5] == 0x71 && value[6] == index
            && value[7] == version && value[8] <= 1
            && value[9] == limitKmh
    }

    public static func readEnabled(_ value: [UInt8]) throws -> Bool {
        guard isReply(value) else { throw FrameError.invalidDisplayCapReply }
        return value[8] == 1
    }

    public enum FrameError: Error, LocalizedError {
        case invalidDisplayCapReply

        public var errorDescription: String? {
            switch self {
            case .invalidDisplayCapReply: return "仪表显示修复回执无效"
            }
        }
    }

    private static func frame(_ payload: [UInt8]) -> [UInt8] {
        [0x5A, 0xA5, UInt8(payload.count), 0x3E, 0x01, 0x70, index] + payload
    }
}
