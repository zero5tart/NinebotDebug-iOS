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
        log("刷新主题目录（16869）…")
        mthClient.queryCatalog(host: targetHost) { [weak self] result in
            guard let self else { return }
            self.catalogBusy = false
            switch result {
            case .success(let catalog):
                self.catalog = catalog
                let used = catalog.slots.filter { $0.used }.count
                self.log("主题目录：\(used)/\(catalog.slots.count) 个槽位已用，当前启用 #\(catalog.activeSlot)")
            case .failure(let error):
                self.log("[ERR] 主题目录读取失败：\(error.localizedDescription)")
                self.alert("主题目录读取失败：\(error.localizedDescription)")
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
        } catch {
            log("[ERR] 主题包校验失败：\(error.localizedDescription)")
            alert("主题包校验未通过：\(error.localizedDescription)")
        }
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
        themeBusy = true
        log("切换主题到槽位 #\(slot)")
        mthClient.selectTheme(host: targetHost, slot: slot) { [weak self] result in
            guard let self else { return }
            self.themeBusy = false
            switch result {
            case .success:
                self.log("已切换主题槽位 #\(slot)，仪表将自动重启刷新资源")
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
        themeBusy = true
        log("删除主题槽位 #\(slot)")
        mthClient.deleteTheme(host: targetHost, slot: slot) { [weak self] result in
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
