import Foundation

/// Standard CRC-32 (IEEE 802.3, same polynomial as zlib): used by the NTM1
/// theme container and the MTH1 16869 data chunks.
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    public static func checksum(_ bytes: [UInt8], offset: Int = 0, count: Int? = nil) -> UInt32 {
        let length = count ?? (bytes.count - offset)
        guard length > 0 else { return 0 }
        var crc: UInt32 = 0xFFFF_FFFF
        var index = offset
        let end = offset + length
        while index < end {
            crc = table[Int((crc ^ UInt32(bytes[index])) & 0xFF)] ^ (crc >> 8)
            index += 1
        }
        return crc ^ 0xFFFF_FFFF
    }
}
