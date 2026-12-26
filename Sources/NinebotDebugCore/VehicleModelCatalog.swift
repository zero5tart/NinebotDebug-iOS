import Foundation

/// Port of `com.reawork.tftpatcher.VehicleModelCatalog`.
///
/// Matching rule kept from the Android tool: the first four characters of the
/// advertised name / vehicle serial select the model. One code can map to
/// several names, in which case they are shown joined by " / ".
public enum VehicleModelCatalog {
    public struct Match: Equatable, Sendable {
        public let code: String
        public let displayName: String
    }

    private struct Entry {
        let code: String
        let name: String
    }

    /// Manual maintenance block — identical to the Android `static {}` list,
    /// duplicates preserved because their order decides the merged label.
    private static let entries: [Entry] = [
        Entry(code: "2PDE", name: "MzMIX 2025"),
        Entry(code: "2PDA", name: "MzMAX 2025"),
        Entry(code: "0WDA", name: "MzMIX 2024"),
        Entry(code: "2PDD", name: "Mz110 2025"),
        Entry(code: "2VDA", name: "MMAX110 Mk2"),
        Entry(code: "2PDA", name: "MMAX2 110P"),
        Entry(code: "1RDA", name: "MMAX2 110P"),
        Entry(code: "1RDF", name: "MMAX2 110P EVA"),
        Entry(code: "N4DE", name: "Dz110P"),
        Entry(code: "N4DI", name: "Dz110P Mk2"),
        Entry(code: "1PDB", name: "Kz110"),
        Entry(code: "0KDK", name: "F2z110 MAX"),
        Entry(code: "0MDA", name: "Cz90"),
        Entry(code: "26DA", name: "Fz1 60"),
        Entry(code: "N9DP", name: "Fz110"),
        Entry(code: "36DC", name: "Fz3 30"),
        Entry(code: "36DB", name: "Fz3 110"),
        Entry(code: "3QDB", name: "Fz5 110"),
        Entry(code: "4LDA", name: "Mz3 30"),
        Entry(code: "4LDB", name: "Mz3 30闪骑"),
        Entry(code: "2HDC", name: "N3 70c"),
        Entry(code: "N9DF", name: "F90M")
    ]

    public static func find(_ advertisedSerial: String?) -> Match? {
        let serial = normalize(advertisedSerial)
        guard serial.count >= 4 else { return nil }
        let code = String(serial.prefix(4))
        let matches = entries.filter { $0.code == code }
        guard let first = matches.first else { return nil }

        var names: [String] = []
        for entry in matches where !names.contains(entry.name) {
            names.append(entry.name)
        }
        return Match(code: first.code, displayName: names.joined(separator: " / "))
    }

    public static func displayName(_ advertisedSerial: String?) -> String? {
        find(advertisedSerial)?.displayName
    }

    public static func scanLabel(_ advertisedSerial: String?) -> String? {
        guard let match = find(advertisedSerial) else { return nil }
        // F90M 系列不展示代号，避免把广播前缀当作车型要求。
        if isF90mSerial(advertisedSerial) { return match.displayName }
        return "\(match.displayName) (\(match.code))"
    }

    /// F90M / Fz110 共用 DIS v2.5.11 与 128 B 锁定 OTA 方案。
    public static func isF90mSerial(_ serial: String?) -> Bool {
        displayName(serial) == "F90M"
    }

    /// 连接/扫描列表展示名：F90M 只显示后四位，避免暴露完整序列号。
    public static func visibleDeviceName(_ advertisedName: String?) -> String {
        guard let advertisedName, !advertisedName.isEmpty else { return "" }
        guard isF90mSerial(advertisedName) else { return advertisedName }
        let serial = normalize(advertisedName)
        return serial.count < 8 ? "****" : "****" + String(serial.suffix(4))
    }

    public static func isKnownSerial(_ advertisedSerial: String?) -> Bool {
        let serial = normalize(advertisedSerial)
        // Android 侧按 15 位过滤；iOS 的广播名偶尔会少一位（或被系统截断），
        // 放宽到 14–15 位，避免真车被「过滤扫描」漏掉。
        guard serial.range(of: "^[A-Z0-9]{14,15}$", options: .regularExpression) != nil else {
            return false
        }
        let code = String(serial.prefix(4))
        return entries.contains { $0.code == code }
    }

    /// The Android scanner rejected `NBNavi*` and otherwise accepted known model
    /// serials plus the generic `0W…` shape.
    public static func isVehicleCandidate(_ advertisedName: String?) -> Bool {
        guard let name = advertisedName else { return false }
        if name.hasPrefix("NBNavi") { return false }
        if isKnownSerial(name) { return true }
        return name.range(of: "^0W[A-Z0-9]{12}$", options: .regularExpression) != nil
    }

    /// 14-character serial returned by the vehicle during pre-communication.
    public static func isValidVehicleSerial(_ serial: String) -> Bool {
        serial.range(of: "[A-Z0-9]{14}", options: .regularExpression) != nil
    }

    private static func normalize(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
