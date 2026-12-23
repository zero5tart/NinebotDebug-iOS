import Foundation
import NinebotDebugCore
import SwiftUI

/// 独立「TFT 刷机」页的状态机：Wi-Fi 凭据读取、TCP 16868 刷机、
/// 16869 主题管理。与「调试」页共用 BLE 连接，但页面与状态完全分离。
@MainActor
final class TftFlasherModel: ObservableObject {
    struct WifiInfo: Equatable {
        var ssid: String
        var password: String
        var ip: String
        var otaPort: Int
    }

    struct Firmware: Equatable {
        var name: String
        var sizeLabel: String
        var md5: String
        var partitions: [String]
    }

    struct FlashState: Equatable {
        var stage: String
        var percent: Int
        var packetIndex: Int
        var packetCount: Int
        var running: Bool
        var speedLabel: String
        var outcome: String?
    }

    struct ThemeSelection {
        var name: String
        var package: ThemePackage
    }

    @Published private(set) var wifiInfo: WifiInfo?
    @Published private(set) var wifiBusy = false
    @Published var host: String
    @Published var portText: String
    @Published private(set) var probeText: String?
    @Published private(set) var probeBusy = false
    @Published private(set) var firmware: Firmware?
    @Published private(set) var flash: FlashState?
    @Published private(set) var catalog: MthProtocol.Catalog?
    @Published private(set) var catalogBusy = false
    @Published private(set) var fsStat: MthProtocol.FsStat?
    @Published private(set) var fsBusy = false
    @Published private(set) var maxThemeBytes = ThemePackage.maxBytes
    @Published private(set) var cleanupText: String?
    @Published private(set) var browserPath = "/data"
    @Published private(set) var browserEntries: [MthProtocol.FsEntry] = []
    @Published private(set) var browserBusy = false
    @Published private(set) var browserText: String?
    @Published private(set) var theme: ThemeSelection?
    @Published private(set) var themeProgress: String?
    @Published private(set) var themeBusy = false
    @Published private(set) var logs: [VehicleHandshakeModel.LogLine] = []
    @Published var alertMessage: String?

    private let ble: VehicleHandshakeModel
    private let otaClient = WifiTftOtaClient()
    private let mthClient = MthClient()
    private var firmwarePackage: TftOtaPackage?

    private static let hostKey = "ninebot.tft.wifi.host"

    init(ble: VehicleHandshakeModel) {
        self.ble = ble
        host = UserDefaults.standard.string(forKey: Self.hostKey) ?? "192.168.1.1"
        portText = String(TftWifiProtocol.defaultPort)
    }

    // MARK: - Derived

    var port: Int {
        Int(portText.trimmingCharacters(in: .whitespaces)) ?? TftWifiProtocol.defaultPort
    }

    var isAuthenticated: Bool { ble.isAuthenticated }
    var isFlashing: Bool { flash?.running == true }
    var canFlash: Bool {
        isAuthenticated && firmwarePackage != nil && !isFlashing && !themeBusy
    }
    var connectionLabel: String {
        isAuthenticated ? "蓝牙已认证 · 可读取 Wi-Fi 凭据" : "请先在「调试」页连接并认证车辆"
    }
    var activeStateLabel: String {
        guard let catalog else { return "未读取" }
        let state = MthProtocol.activeStateText(catalog.activeState)
        return catalog.activeSlot == MthProtocol.builtinSlot ? "内置主题" : "槽位 #\(catalog.activeSlot) · \(state)"
    }
    /// One-line capacity summary for the `/data` progress bar.
    var fsSummary: String? {
        guard let fsStat else { return nil }
        let total = ByteCountFormatter.string(fromByteCount: Int64(fsStat.totalBytes), countStyle: .file)
        let used = ByteCountFormatter.string(fromByteCount: Int64(fsStat.usedBytes), countStyle: .file)
        let mios = ByteCountFormatter.string(fromByteCount: Int64(fsStat.miosBytes), countStyle: .file)
        let orphan = ByteCountFormatter.string(fromByteCount: Int64(fsStat.orphanBytes), countStyle: .file)
        return "已用 \(used) / \(total) · 主题 \(mios)（\(fsStat.miosFiles) 项）· 残留 \(orphan)（\(fsStat.orphanFiles) 项）"
    }

    func log(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logs.append(VehicleHandshakeModel.LogLine(time: formatter.string(from: Date()), text: text))
        if logs.count > 400 { logs.removeFirst(logs.count - 400) }
    }

    // MARK: - Wi-Fi credentials (BLE registers)

    func readWifiInfo() {
        guard ble.isAuthenticated else {
            alert("请先在「调试」页完成蓝牙连接与 Encryption2 认证")
            return
        }
        guard !wifiBusy else { return }
        wifiBusy = true
        wifiInfo = nil
        log("读取 TFT Wi-Fi 凭据：reg 0xE3 / 0xEB / 0xEF / 0xF3")
        readRegisters(
            [(0xE3, 16, 3.5), (0xEB, 8, 2.5), (0xEF, 4, 3.0), (0xF3, 4, 2.5)]
        ) { [weak self] results in
            guard let self else { return }
            self.wifiBusy = false
            guard let ssidBytes = results[0xE3] else {
                self.alert("未能读取车机 Wi-Fi SSID（reg 0xE3），请确认仪表已开机且未被锁车")
                return
            }
            let ssid = Self.trimNullAscii(ssidBytes)
            let password = Self.trimNullAscii(results[0xEB] ?? [])
            var ip = "192.168.1.1"
            if let ipBytes = results[0xEF], let parsed = Self.ipv4(ipBytes), parsed != "0.0.0.0" {
                ip = parsed
            }
            var port = TftWifiProtocol.defaultPort
            if let portBytes = results[0xF3], !portBytes.isEmpty {
                let value = portBytes.count >= 4
                    ? NinebotFrames.readIntLE(portBytes, 0)
                    : NinebotFrames.readUnsignedShortLE(portBytes, 0)
                if value > 0, value <= 65535 { port = value }
            }
            let info = WifiInfo(ssid: ssid, password: password, ip: ip, otaPort: port)
            self.wifiInfo = info
            self.host = ip
            self.portText = String(port)
            UserDefaults.standard.set(ip, forKey: Self.hostKey)
            self.log("SSID=\(ssid.isEmpty ? "(空)" : ssid) 密码=\(password.isEmpty ? "(空)" : password) IP=\(ip) 端口=\(port)")
        }
    }

    private func readRegisters(
        _ steps: [(register: UInt8, length: Int, timeout: TimeInterval)],
        results: [UInt8: [UInt8]] = [:],
        completion: @escaping ([UInt8: [UInt8]]) -> Void
    ) {
        guard let step = steps.first else {
            completion(results)
            return
        }
        ble.readTftRegister(step.register, length: step.length, timeout: step.timeout) { [weak self] result in
            DispatchQueue.main.async {
                var merged = results
                if case .success(let bytes) = result { merged[step.register] = bytes }
                self?.readRegisters(Array(steps.dropFirst()), results: merged, completion: completion)
            }
        }
    }

    // MARK: - Connectivity

    func testConnection() {
        guard !probeBusy else { return }
        let target = host.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        probeBusy = true
        probeText = "正在测试 \(target):\(port)…"
        log("测试 TCP \(target):\(port)")
        otaClient.testReachable(host: target, port: port) { [weak self] result in
            guard let self else { return }
            self.probeBusy = false
            switch result {
            case .success(let milliseconds):
                self.probeText = String(format: "TCP %@:%d 可达（RTT %.0f ms）", target, self.port, milliseconds)
                self.log("TCP 可达，RTT \(Int(milliseconds)) ms")
            case .failure(let error):
                self.probeText = "连接失败：\(error.localizedDescription)"
                self.log("[ERR] TCP 连接失败：\(error.localizedDescription)")
            }
        }
    }

    func saveHost() {
        UserDefaults.standard.set(host, forKey: Self.hostKey)
    }

    // MARK: - Firmware

    func importFirmware(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bytes = [UInt8](try Data(contentsOf: url))
            guard !bytes.isEmpty else {
                alert("固件文件为空")
                return
            }
            log("读取固件 \(url.lastPathComponent)（\(bytes.count) B），开始 D2X5 校验…")
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let package = try TftOtaPackage.validate(bytes)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.firmwarePackage = package
                        self.firmware = Firmware(
                            name: url.lastPathComponent,
                            sizeLabel: ByteCountFormatter.string(fromByteCount: Int64(package.totalBytes), countStyle: .file),
                            md5: package.md5.map { String(format: "%02x", $0) }.joined(),
                            partitions: package.partitions.map { "\($0.name) (\($0.bytes.count) B)" }
                        )
                        self.log("D2X5 校验通过：\(package.partitions.count) 个分区，MD5=\(package.md5.map { String(format: "%02x", $0) }.joined())")
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        self?.log("[ERR] 固件校验失败：\(error.localizedDescription)")
                        self?.alert("固件格式校验未通过：\(error.localizedDescription)")
                    }
                }
            }
        } catch {
            alert("固件读取失败：\(error.localizedDescription)")
        }
    }

    func startFlash() {
        guard let package = firmwarePackage, let firmware else {
            alert("请先选择本地 .bin 固件包")
            return
        }
        guard ble.isAuthenticated else {
            alert("请先在「调试」页完成蓝牙认证")
            return
        }
        guard !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        flash = FlashState(
            stage: "正在连接 \(targetHost):\(port)…",
            percent: 0,
            packetIndex: 0,
            packetCount: 0,
            running: true,
            speedLabel: "-",
            outcome: nil
        )
        log("=== 开始 Wi-Fi TFT OTA \(targetHost):\(port) \(firmware.name)（\(package.totalBytes) B）===")
        otaClient.flash(
            host: targetHost,
            port: port,
            package: package,
            listener: .init(
                onStage: { [weak self] text in self?.updateFlash { $0.stage = text } },
                onProgress: { [weak self] percent, index, count, speed in
                    self?.updateFlash {
                        $0.percent = percent
                        $0.packetIndex = index
                        $0.packetCount = count
                        $0.speedLabel = speed > 0 ? String(format: "%.1f KB/s", speed / 1024) : "-"
                    }
                }
            )
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.updateFlash {
                    $0.running = false
                    $0.percent = 100
                    $0.outcome = "刷机指令已完成，等待仪表自动重启"
                    $0.stage = "完成"
                }
                self.log("Wi-Fi OTA 完成：等待仪表写入 4 个分区并重启")
            case .failure(let error):
                self.updateFlash {
                    $0.running = false
                    $0.outcome = error.localizedDescription
                    $0.stage = "失败"
                }
                self.log("[ERR] Wi-Fi OTA 失败：\(error.localizedDescription)")
                self.alert("刷机失败：\(error.localizedDescription)")
            }
        }
    }

    func cancelFlash() {
        otaClient.cancel()
        log("已请求取消刷机")
    }

    private func updateFlash(_ mutate: (inout FlashState) -> Void) {
        guard var state = flash else { return }
        mutate(&state)
        flash = state
    }

    // MARK: - Themes (MTH1 / NTM1)

    func refreshCatalog() {
        guard !catalogBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        catalogBusy = true
        log("刷新主题目录与 /data 容量（16869）…")
        mthClient.queryCatalog(host: targetHost, includeFsStat: true) { [weak self] result in
            guard let self else { return }
            self.catalogBusy = false
            switch result {
            case .success(let snapshot):
                self.catalog = snapshot.catalog
                self.fsStat = snapshot.fsStat
                self.maxThemeBytes = snapshot.maxThemeBytes > 0
                    ? snapshot.maxThemeBytes
                    : ThemePackage.maxBytes
                let used = snapshot.catalog.slots.filter { $0.used }.count
                self.log("主题目录（\(snapshot.transport)）：\(used)/\(snapshot.catalog.slots.count) 槽位已用，"
                    + "当前 \(self.activeStateLabel)；上限 \(ByteCountFormatter.string(fromByteCount: Int64(self.maxThemeBytes), countStyle: .file))")
                if let summary = self.fsSummary {
                    self.log("/data \(summary)")
                } else {
                    self.log("车机未返回 /data 容量（固件可能不支持 FS_STAT）")
                }
            case .failure(let error):
                self.log("[ERR] 主题目录读取失败：\(error.localizedDescription)")
                self.alert("主题目录读取失败：\(error.localizedDescription)")
            }
        }
    }

    /// `clean = true` asks the cluster to drop orphaned `/data/mios` leftovers
    /// (interrupted uploads) and reports how much came back.
    func refreshFsStat(clean: Bool = false) {
        guard !fsBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        fsBusy = true
        cleanupText = nil
        log(clean ? "请求清理 /data 残留…" : "读取 /data 容量…")
        mthClient.fsStat(host: targetHost, clean: clean) { [weak self] result in
            guard let self else { return }
            self.fsBusy = false
            switch result {
            case .success(let stat):
                guard let stat else {
                    self.log("车机固件不返回 /data 容量（FS_STAT 未实现）")
                    return
                }
                self.fsStat = stat
                if clean {
                    let freed = ByteCountFormatter.string(fromByteCount: Int64(stat.reclaimedBytes), countStyle: .file)
                    self.cleanupText = "已回收 \(freed) · \(stat.reclaimedFiles) 个残留文件"
                    self.log("残留清理完成：回收 \(freed)，\(stat.reclaimedFiles) 个文件")
                }
                if let summary = self.fsSummary {
                    self.log("/data \(summary)")
                }
            case .failure(let error):
                self.log("[ERR] /data 容量读取失败：\(error.localizedDescription)")
                self.alert(error.localizedDescription)
            }
        }
    }

    func cleanOrphans() {
        refreshFsStat(clean: true)
    }

    // MARK: - /data 文件管理

    func openDir(_ path: String) {
        guard !browserBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        browserBusy = true
        browserText = nil
        mthClient.listDir(host: targetHost, path: path) { [weak self] result in
            guard let self else { return }
            self.browserBusy = false
            switch result {
            case .success(let entries):
                self.browserPath = path
                self.browserEntries = entries
                self.log("列出 \(path)：\(entries.count) 项")
            case .failure(let error):
                self.browserText = error.localizedDescription
                self.log("[ERR] 列出 \(path) 失败：\(error.localizedDescription)")
            }
        }
    }

    func openParentDir() {
        guard browserPath != "/data" else { return }
        let parent = (browserPath as NSString).deletingLastPathComponent
        openDir(parent.isEmpty ? "/data" : parent)
    }

    func deleteEntry(_ entry: MthProtocol.FsEntry) {
        guard !browserBusy, !isFlashing else { return }
        guard entry.isDeletable else {
            alert("iOS 版只允许删除 /data/mios 下的文件，其他路径保持只读")
            return
        }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else { return }
        browserBusy = true
        browserText = nil
        log("删除 \(entry.path)…")
        mthClient.deleteEntry(host: targetHost, path: entry.path, allowSystemDanger: false) { [weak self] result in
            guard let self else { return }
            self.browserBusy = false
            switch result {
            case .success(let freed):
                let size = ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .file)
                self.browserText = "已删除 \(entry.name)，释放 \(size)"
                self.log("已删除 \(entry.path)，释放 \(size)")
                self.openDir(self.browserPath)
                self.refreshFsStat()
            case .failure(let error):
                self.browserText = error.localizedDescription
                self.log("[ERR] 删除 \(entry.path) 失败：\(error.localizedDescription)")
                self.alert("删除失败：\(error.localizedDescription)")
            }
        }
    }

    func importTheme(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bytes = [UInt8](try Data(contentsOf: url))
            let package = try ThemePackage.validate(bytes)
            theme = ThemeSelection(name: url.lastPathComponent, package: package)
            log("主题包校验通过：\(package.slug)「\(package.title)」\(package.totalBytes) B")
            if let warning = themeWarning(for: package) {
                alert(warning)
            }
        } catch {
            log("[ERR] 主题包校验失败：\(error.localizedDescription)")
            alert("主题包校验未通过：\(error.localizedDescription)")
        }
    }

    /// Local pre-flight: the cluster enforces the same limits with status 8.
    private func themeWarning(for package: ThemePackage) -> String? {
        if package.totalBytes > maxThemeBytes {
            let limit = ByteCountFormatter.string(fromByteCount: Int64(maxThemeBytes), countStyle: .file)
            return "主题包超过车机上限 \(limit)，请先升级车机固件或换更小的主题"
        }
        if let fsStat, package.totalBytes + 65_536 > fsStat.freeBytes {
            let free = ByteCountFormatter.string(fromByteCount: Int64(fsStat.freeBytes), countStyle: .file)
            return "车机 /data 剩余 \(free)，空间可能不足，建议先清理残留"
        }
        return nil
    }

    func uploadTheme(activate: Bool) {
        guard let theme else {
            alert("请先选择本地 .ntm 主题包")
            return
        }
        guard !themeBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else {
            alert("请填写车机 Wi-Fi IP")
            return
        }
        themeBusy = true
        themeProgress = "准备上传「\(theme.package.title)」…"
        log("开始上传主题 \(theme.name) → 16869")
        mthClient.uploadTheme(
            host: targetHost,
            package: theme.package,
            activate: activate
        ) { [weak self] offset, total, stage in
            guard let self else { return }
            let percent = total > 0 ? min(100, offset * 100 / total) : 0
            self.themeProgress = "\(stage) · \(percent)%"
        } completion: { [weak self] result in
            guard let self else { return }
            self.themeBusy = false
            switch result {
            case .success(let activeSlot):
                self.themeProgress = "上传完成，当前启用槽位 #\(activeSlot)"
                self.log("主题上传完成，启用槽位 #\(activeSlot)")
                self.refreshCatalog()
            case .failure(let error):
                self.themeProgress = nil
                self.log("[ERR] 主题上传失败：\(error.localizedDescription)")
                self.alert("主题上传失败：\(error.localizedDescription)")
            }
        }
    }

    func selectTheme(slot: Int) {
        guard !themeBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else { return }
        let entry = catalog?.slots.first { $0.slot == slot }
        if let entry, !entry.used {
            alert("槽位 #\(slot) 为空，无法切换")
            return
        }
        themeBusy = true
        log("切换主题到槽位 #\(slot)")
        mthClient.selectTheme(
            host: targetHost,
            slot: slot,
            expectedSeq: catalog?.sequence ?? 0,
            expectedSlotCRC: entry?.crc32 ?? 0,
            enforceIdentity: entry != nil
        ) { [weak self] result in
            guard let self else { return }
            self.themeBusy = false
            switch result {
            case .success(let active):
                self.log("已切换主题，当前启用 #\(active)，仪表将自动重启刷新资源")
                self.refreshCatalog()
            case .failure(let error):
                self.log("[ERR] 切换主题失败：\(error.localizedDescription)")
                self.alert("切换主题失败：\(error.localizedDescription)")
            }
        }
    }

    func deleteTheme(slot: Int) {
        guard !themeBusy, !isFlashing else { return }
        let targetHost = host.trimmingCharacters(in: .whitespaces)
        guard !targetHost.isEmpty else { return }
        if let catalog, slot == catalog.activeSlot {
            alert("槽位 #\(slot) 正在使用中，请先切换到其他槽位再删除")
            return
        }
        let entry = catalog?.slots.first { $0.slot == slot }
        themeBusy = true
        log("删除主题槽位 #\(slot)")
        mthClient.deleteTheme(
            host: targetHost,
            slot: slot,
            expectedSeq: catalog?.sequence ?? 0,
            expectedSlotCRC: entry?.crc32 ?? 0
        ) { [weak self] result in
            guard let self else { return }
            self.themeBusy = false
            switch result {
            case .success:
                self.log("已删除主题槽位 #\(slot)")
                self.refreshCatalog()
            case .failure(let error):
                self.log("[ERR] 删除主题失败：\(error.localizedDescription)")
                self.alert("删除主题失败：\(error.localizedDescription)")
            }
        }
    }

    /// Interrupted uploads leave `used` slots without the verified bit.
    func slotStatusText(_ slot: MthProtocol.Slot, activeSlot: Int) -> String {
        var parts: [String] = ["\(slot.slug) · \(ByteCountFormatter.string(fromByteCount: Int64(slot.size), countStyle: .file))"]
        if slot.isPendingPromotion { parts.append("试跑未转正") }
        if slot.slot == activeSlot { parts.append("使用中") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Helpers

    func alert(_ text: String) {
        alertMessage = text
        log("[提示] \(text)")
    }

    private static func trimNullAscii(_ bytes: [UInt8]) -> String {
        guard !bytes.isEmpty else { return "" }
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        return String(decoding: bytes[0..<end], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Same byte-order sniffing as the Android tool: some firmwares report the
    /// IPv4 address in reverse order.
    private static func ipv4(_ bytes: [UInt8]) -> String? {
        guard bytes.count >= 4 else { return nil }
        let a = Int(bytes[0]), b = Int(bytes[1]), c = Int(bytes[2]), d = Int(bytes[3])
        if a == 0, b == 0, c == 0, d == 0 { return "0.0.0.0" }
        let forwardPrivate = (a == 192 && b == 168) || a == 10 || (a == 172 && (16...31).contains(b))
        let reversePrivate = (d == 192 && c == 168) || d == 10 || (d == 172 && (16...31).contains(c))
        if forwardPrivate || !reversePrivate {
            return "\(a).\(b).\(c).\(d)"
        }
        return "\(d).\(c).\(b).\(a)"
    }
}
