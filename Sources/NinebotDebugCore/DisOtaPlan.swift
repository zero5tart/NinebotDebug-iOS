import Foundation

/// DIS 传输分片（对应上游 `DisOtaPlan`）。
///
/// 与固件是否含灯效补丁无关，只决定 IAP 每包长度：
/// - 标准 128 B；
/// - MTU ≥ 240 时使用 224 B 扇区对齐快传；
/// - F90M / Fz110 的密钥只在 1024 的整数倍包边界推进，因此强制 128 B。
public struct DisOtaPlan {
    public static let standard = 128
    public static let fast = 224
    public static let sector = 4096
    public static let fastMinMtu = 240

    public let locked: Bool
    public let isFast: Bool
    private let firmware: [UInt8]
    private let offsets: [Int]

    public init(firmware: [UInt8], mtu: Int, f90mProfile: Bool, serial: String?) {
        self.firmware = firmware
        let f90mSerial = serial.map { VehicleModelCatalog.isF90mSerial($0) } ?? false
        locked = f90mProfile || f90mSerial
        isFast = !locked && mtu >= Self.fastMinMtu
        let limit = isFast ? Self.fast : Self.standard

        var result: [Int] = []
        var offset = 0
        while offset < firmware.count {
            result.append(offset)
            let sectorRemaining = Self.sector - offset % Self.sector
            let remaining = min(sectorRemaining, firmware.count - offset)
            offset += min(limit, remaining)
        }
        offsets = result
    }

    public var packetCount: Int { offsets.count }

    /// 末包仅在标准模式下补零到 128 B；CRC 仍按原始字节计算。
    public func packet(_ index: Int) -> [UInt8] {
        let start = offsets[index]
        let end = index + 1 < offsets.count ? offsets[index + 1] : firmware.count
        if isFast {
            return Array(firmware[start..<end])
        }
        var chunk = Array(firmware[start..<min(start + Self.standard, firmware.count)])
        if chunk.count < Self.standard {
            chunk.append(contentsOf: [UInt8](repeating: 0, count: Self.standard - chunk.count))
        }
        return chunk
    }

    public var modeLabel: String {
        if isFast { return "224B 扇区对齐模式" }
        return locked ? "128B 标准模式（F90M 兼容锁定）" : "128B 标准模式"
    }
}
