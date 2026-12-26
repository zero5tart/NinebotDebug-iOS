import Foundation
import SwiftUI
import CoreBluetooth
import CryptoKit
import NinebotDebugCore

/// State machine behind the single screen. Mirrors the fields and methods of
/// `VehicleHandshakeActivity` (selectedFirmware, otaInProgress, light command,
/// custom firmware, report text) with SwiftUI-friendly published state.
@MainActor
final class VehicleHandshakeModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning
        case connecting
        case ready
        case authenticated
        case failed
    }

    struct LogLine: Identifiable, Equatable {
        let id = UUID()
        let time: String
        let text: String
    }

    struct OTAState: Equatable {
        var title: String
        var stage: String
        var percent: Int
        var packetIndex: Int
        var packetCount: Int
        var running: Bool
        /// 进度卡运行中标题；读回探测不是写入，显示「探测中」。
        var runningTitle: String = "写入中"
        var outcome: String?
    }

    struct LocalFirmware: Equatable {
        var name: String
        var sha256: String
        var bytes: Data

        var sizeLabel: String {
            ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file)
        }

        var recommendedLabel: String? { nil }
    }

    enum FirmwareKind {
        case stock
        case speed
        case f2zRescue
        case pBreath
        case mz3Toggle
        case mz3TftEgg
        case mzMixTftMenu
        case nzMixBoost
        case tftStock
        case customDIS
        case customTFT
    }

    // MARK: - Published state

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hits: [VehicleScanner.Hit] = []
    @Published private(set) var statusText = "等待扫描车辆"
    @Published private(set) var logLines: [LogLine] = []
    @Published private(set) var identity: VehicleBleClient.Identity?
    @Published private(set) var isAuthenticated = false
    @Published private(set) var isPairing = false
    @Published private(set) var ota: OTAState?
    @Published private(set) var bluetoothState: CBManagerState = .unknown

    @Published var selectedFirmware: String = FirmwareLibrary.mzMixV1
    @Published var customDIS: LocalFirmware?
    @Published var customTFT: LocalFirmware?
    @Published var lightColor: UInt32 = 0xFFFF40A0
    @Published private(set) var lightingParking: LightingProtocol.State?
    @Published private(set) var lightingRunning: LightingProtocol.State?
    @Published private(set) var lightingBusy = false
    @Published private(set) var displayCapEnabled: Bool?
    @Published private(set) var displayCapBusy = false
    @Published private(set) var mz3SpeedUnlocked: Bool?
    @Published private(set) var mz3SpeedRaw: UInt16?
    @Published private(set) var mz3SpeedBusy = false
    @Published var alertMessage: String?

    private let scanner = VehicleScanner()
    private let keyStore = PairingKeyStore()
    private lazy var client = VehicleBleClient(listener: self)
    /// 本次连接是否已用钥匙串密钥自动认证过；precomm 会重复上报身份，
    /// 不加标记会触发多次 login 并互相抢在途请求。
    private var autoLoginAttempted = false
    /// 自动认证失败过的序列号：刷机后旧密钥失效，重连时不再自动重试。
    private var autoLoginFailedSerial: String?
    /// 最近一次点击连接的设备；链路被其它 App 占用时用它支持「再次点击强制接管」。
    private var requestedHit: VehicleScanner.Hit?
    private var conflictHit: VehicleScanner.Hit?
    private var otaTitle = ""
    private var otaIsTFT = false
    // OTA 剩余时间估算（对应上游 updateOtaRemainingTime）
    private var otaStartedAt: Date?
    private var otaLastAt: Date?
    private var otaLastPacket = 0
    private var otaSmoothedMsPerPacket: Double = 0

    init() {
        scanner.onHits = { [weak self] hits in
            Task { @MainActor in
                self?.hits = hits
                self?.autoMatchFirmware(hits)
            }
        }
        scanner.onState = { [weak self] state in
            Task { @MainActor in
                self?.bluetoothState = state
                if state == .poweredOff { self?.status("请先开启系统蓝牙") }
            }
        }
        scanner.onFinished = { [weak self] unfiltered in
            Task { @MainActor in
                guard let self else { return }
                // 扫描中点选设备会先 stop()，此时已在连接流程里，不要覆盖状态。
                if self.phase == .connecting { return }
                if self.phase == .scanning {
                    self.phase = self.hits.isEmpty ? .idle : .ready
                }
                if self.hits.isEmpty {
                    self.status(unfiltered
                        ? "无过滤扫描未发现任何 BLE 广播，请确认距离、蓝牙状态"
                        : "没有扫描到具名 BLE 车辆。请缩短距离后重试")
                } else {
                    self.status(unfiltered
                        ? "无过滤扫描完成，请人工选择 BLE 设备（不会自动连接）"
                        : "扫描完成，请选择车辆")
                }
            }
        }
    }

    // MARK: - Derived

    var isBusy: Bool { phase == .scanning || phase == .connecting || isPairing || ota?.running == true }
    /// 扫描过程中列表也可以点：点击即结束扫描并直接连接。
    var canSelectHit: Bool {
        (phase == .scanning || phase == .ready) && !isPairing && ota?.running != true
    }
    var canFlash: Bool { isAuthenticated && ota?.running != true }

    var deviceLabel: String {
        guard let identity else { return "未连接" }
        let model = VehicleModelCatalog.displayName(identity.serial) ?? "Ninebot"
        return "\(model) · \(maskedSerial(identity.serial))"
    }

    var firmwareProfileLabel: String { FirmwareLibrary.operationProfileLabel(selectedFirmware) }
    var hasTFT: Bool { FirmwareLibrary.hasTftFirmware(selectedFirmware) }
    /// MMax110MK2 只提供原厂包，没有独立的解速固件。
    var supportsSpeedFirmware: Bool { FirmwareLibrary.hasSpeedFirmware(selectedFirmware) }
    var showsNzMixBoost: Bool { FirmwareLibrary.isNzMixProfile(selectedFirmware) }
    /// F2z 110 Max 的 DIS 2401 灯效包制作入口。
    var supportsF2ZLighting: Bool { FirmwareLibrary.isF2z110MaxProfile(selectedFirmware) }
    var showsF2zRescue: Bool { FirmwareLibrary.isF2z110Profile(selectedFirmware) }
    var tftTitle: String {
        if FirmwareLibrary.isMz3Profile(selectedFirmware)
            || FirmwareLibrary.isMzMax2025Profile(selectedFirmware)
            || FirmwareLibrary.isFz330Profile(selectedFirmware)
            || FirmwareLibrary.isFz3Profile(selectedFirmware) {
            return "TFT · 原厂 v607"
        }
        return FirmwareLibrary.isF2z110Profile(selectedFirmware) ? "TFT · 原厂 v342" : "TFT · 原厂 v341"
    }
    /// MZ3 30 可控速度显示（DIS 0xFE）与彩蛋 TFT 仅对 MZ3 30 开放。
    var supportsMz3SpeedToggle: Bool { FirmwareLibrary.supportsMz3SpeedToggle(selectedFirmware) }
    var canToggleMz3Speed: Bool {
        supportsMz3SpeedToggle && isAuthenticated && !mz3SpeedBusy && ota?.running != true
    }
    /// 独立灯光、0xF7 显示上限控制与功率面板仅对 MZMIX2024 开放。
    var supportsLighting: Bool { FirmwareLibrary.hasLightingSettings(selectedFirmware) }
    var supportsDisplayCap: Bool { supportsLighting }
    var canEditLighting: Bool { supportsLighting && isAuthenticated && !lightingBusy && ota?.running != true }
    var canToggleDisplayCap: Bool {
        supportsDisplayCap && isAuthenticated && !displayCapBusy && ota?.running != true
    }
    var isThirdPartySpeed: Bool { FirmwareLibrary.isThirdPartySpeedProfile(selectedFirmware) }
    var speedThirdPartyNote: String? {
        isThirdPartySpeed ? "第三方用户上传固件" : nil
    }
    var speedOperationTitle: String {
        switch true {
        case FirmwareLibrary.isVzMixProfile(selectedFirmware): return "DIS · VZ MIX v3.2.7 解速"
        case FirmwareLibrary.isMz1Profile(selectedFirmware): return "DIS · MZ1 30 解速 + KW"
        case FirmwareLibrary.isMmax110Mk2Profile(selectedFirmware): return "DIS · 暂无独立解速固件"
        case FirmwareLibrary.isNzMixProfile(selectedFirmware): return "DIS · 第三方显示固件 V1.3.14"
        default: return "DIS · 速度解锁"
        }
    }
    var speedOperationDetail: String {
        switch true {
        case FirmwareLibrary.isVzMixProfile(selectedFirmware): return "第三方用户上传 · 尚未实车验证"
        case FirmwareLibrary.isMz1Profile(selectedFirmware): return "第三方用户上传 · 解速 + KW · 尚未实车验证"
        case FirmwareLibrary.isMmax110Mk2Profile(selectedFirmware): return "MMax110MK2 仅提供原厂固件"
        case FirmwareLibrary.isNzMixProfile(selectedFirmware): return "第三方显示修改 · 格式与兼容性尚未实车验证"
        default: return "只解除速度显示上限 · \(selectedFirmware)"
        }
    }

    var lightHex: String { String(format: "#%06X", lightColor & 0xFFFFFF) }

    var logText: String { logLines.map { "\($0.time)  \($0.text)" }.joined(separator: "\n") }

    // MARK: - Scanning / connection

    func scan(unfiltered: Bool) {
        guard !isBusy else { return }
        hits = []
        phase = .scanning
        status(unfiltered ? "无过滤扫描中：正在收集全部 BLE 广播…" : "扫描中，请让车辆仪表保持通电…")
        log(unfiltered ? "startUnfilteredScan" : "startScan")
        scanner.start(unfiltered: unfiltered)
    }

    func stopScan() {
        scanner.stop()
        if phase == .scanning { phase = .idle }
    }

    func connect(_ hit: VehicleScanner.Hit) {
        guard canSelectHit else { return }
        if phase == .scanning { scanner.stop() }
        phase = .connecting
        autoLoginAttempted = false
        applyFirmwareForVehicle(hit.name)
        log("选择设备 name=\(hit.name) len=\(hit.name.count) model=\(VehicleModelCatalog.displayName(hit.name) ?? "未匹配")"
            + (hit.isConnected ? " [系统已连接]" : ""))
        status("正在连接 \(VehicleModelCatalog.displayName(hit.name) ?? hit.name)…")
        // 上一轮因「被其他 App 占用」失败时，用户再点同一台设备表示同意强制接管。
        let takeover = conflictHit?.id == hit.id
        conflictHit = nil
        requestedHit = hit
        client.connect(identifier: hit.id, advertisedName: hit.name, forceTakeover: takeover)
    }

    func pair() {
        guard identity != nil, !isAuthenticated, !isPairing else { return }
        isPairing = true
        status("正在准备配对…")
        // 自动认证可能仍占着在途请求（车机刷机后旧密钥不再应答），
        // 先取消它，避免用户只看到「上一条 BLE 请求尚未完成」。
        client.cancelInFlightRequest()
        client.pair { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPairing = false
                switch result {
                case .success(let key):
                    if let serial = self.identity?.serial {
                        try? self.keyStore.save(key, for: serial)
                        self.log("配对密钥已保存到钥匙串（\(self.maskedSerial(serial))）")
                    }
                    self.autoLoginFailedSerial = nil
                    self.isAuthenticated = true
                    self.phase = .authenticated
                    self.status("配对及车辆认证成功")
                case .failure(let error):
                    self.status("配对失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func disconnect() {
        client.disconnect()
        resetConnection("已断开车辆连接")
    }

    private func resetConnection(_ message: String) {
        isAuthenticated = false
        identity = nil
        lightingParking = nil
        lightingRunning = nil
        lightingBusy = false
        displayCapEnabled = nil
        displayCapBusy = false
        mz3SpeedUnlocked = nil
        mz3SpeedRaw = nil
        mz3SpeedBusy = false
        phase = .failed
        status(message)
        if message.contains("正被其他 App") {
            conflictHit = requestedHit
            log("link_conflict=link_held_by_other_app")
        }
    }

    private func applyFirmwareForVehicle(_ serial: String) {
        if let profile = FirmwareLibrary.profile(forSerial: serial), profile != selectedFirmware {
            selectedFirmware = profile
            log("自动切换固件方案：\(profile)")
        }
    }

    /// 扫描结果里只有一种已知车型时，提前把固件方案切过去，
    /// 不再等到点击连接才切换（扫描列表与固件卡片保持一致）。
    private func autoMatchFirmware(_ hits: [VehicleScanner.Hit]) {
        guard !isAuthenticated else { return }
        let profiles = Set(hits.compactMap { FirmwareLibrary.profile(forSerial: $0.name) })
        guard profiles.count == 1, let profile = profiles.first, profile != selectedFirmware else { return }
        selectedFirmware = profile
        log("扫描匹配：\(VehicleModelCatalog.displayName(hits.first?.name) ?? "未知车型") → 固件方案 \(profile)")
    }

    private func attemptStoredLogin() {
        guard let identity, identity.savedKey else { return }
        guard autoLoginFailedSerial != identity.serial else {
            status("本机保存的密钥上次认证失败，请点「临时配对认证」重新配对")
            return
        }
        guard !autoLoginAttempted, let key = keyStore.load(identity.serial) else { return }
        autoLoginAttempted = true
        status("正在使用本机保存的密钥认证…")
        client.login(key16: key) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.isAuthenticated = true
                    self.phase = .authenticated
                    self.status("本机密钥认证成功")
                case .failure(let error):
                    self.autoLoginFailedSerial = identity.serial
                    self.status("本机密钥失效，请临时配对：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Firmware import

    /// TFT 板（0x23）寄存器读取，供独立「TFT 刷机」页读取 Wi-Fi Direct 凭据。
    func readTftRegister(
        _ register: UInt8,
        length: Int,
        timeout: TimeInterval,
        completion: @escaping (Result<[UInt8], Error>) -> Void
    ) {
        guard isAuthenticated else {
            completion(.failure(VehicleBleClient.Failure.message("请先在「调试」页完成蓝牙连接与认证")))
            return
        }
        client.readBoardRegister(
            board: NinebotFrames.boardTFT,
            register: register,
            length: length,
            timeout: timeout,
            completion: completion
        )
    }

    func importFirmware(from url: URL, tft: Bool) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else {
                status("固件文件为空")
                return
            }
            let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            if tft, FirmwareLibrary.isRemovedTftFirmware(sha256: sha) {
                status("该开机动画固件已被禁用")
                return
            }
            let firmware = LocalFirmware(name: url.lastPathComponent, sha256: sha, bytes: data)
            if tft { customTFT = firmware } else { customDIS = firmware }
            let label = FirmwareLibrary.recommendedFirmwareLabel(sha256: sha, tft: tft)
            log("[CUSTOM FW] target=\(tft ? "TFT 0x23" : "DIS 0x01") name=\(firmware.name) size=\(data.count) sha256=\(sha) match=\(label ?? "custom")")
            status("已选择 \(firmware.name)（\(label ?? "自定义固件")）")
        } catch {
            status("固件文件读取失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Flashing

    func flash(_ kind: FirmwareKind) {
        guard canFlash else {
            alertMessage = isAuthenticated
                ? "已有操作正在执行"
                : "车辆尚未完成 Encryption2 认证，请先连接并配对"
            return
        }
        do {
            let job = try firmwareJob(kind)
            otaTitle = job.title
            otaIsTFT = job.tft
            ota = OTAState(
                title: job.title,
                stage: "正在校验固件…",
                percent: 0,
                packetIndex: 0,
                packetCount: 0,
                running: true,
                outcome: nil
            )
            log("[\(job.tft ? "TFT" : "DIS")] start \(job.title) size=\(job.bytes.count)")
            status("\(job.tft ? "TFT" : "DIS") OTA：准备中…")
            resetOTATimeEstimate()

            let bytes = [UInt8](job.bytes)
            if job.tft {
                client.startTftOta(firmware: bytes, listener: self) { result in
                    Task { @MainActor [weak self] in self?.finishOTA(result) }
                }
            } else {
                client.startDisOta(firmware: bytes,
                                   f90mProfile: FirmwareLibrary.isF90mProfile(selectedFirmware),
                                   listener: self) { result in
                    Task { @MainActor [weak self] in self?.finishOTA(result) }
                }
            }
        } catch {
            status("无法开始写入：\(error.localizedDescription)")
        }
    }

    private func finishOTA(_ result: Result<Void, Error>) {
        ota?.running = false
        switch result {
        case .success:
            ota?.percent = 100
            ota?.outcome = "完成 · IAP CRC 已通过"
            status("\(otaTitle) 完成：IAP CRC 已通过；若车辆重启，请等仪表亮起后重新连接")
            log("[OTA] completed \(otaTitle)")
        case .failure(let error):
            ota?.outcome = "失败 · \(error.localizedDescription)"
            status("\(otaTitle) 失败：\(error.localizedDescription)")
            log("[OTA] failed \(otaTitle): \(error.localizedDescription)")
        }
    }

    func dismissOTA() {
        guard ota?.running != true else { return }
        ota = nil
    }

    // MARK: - Experimental firmware readback probe

    /// 实验性 DIS 固件读回探测（spike）：只发读形态帧，验证 BLE 能否读回
    /// 仪表固件；全部原始响应写入报告，供实车验证后分析。
    func probeFirmwareReadback() {
        guard canFlash else {
            alertMessage = isAuthenticated
                ? "已有操作正在执行"
                : "车辆尚未完成 Encryption2 认证，请先连接并配对"
            return
        }
        otaTitle = "DIS 固件读回探测（实验）"
        otaIsTFT = false
        ota = OTAState(
            title: otaTitle,
            stage: "正在准备探测…",
            percent: 0,
            packetIndex: 0,
            packetCount: 0,
            running: true,
            runningTitle: "探测中",
            outcome: nil
        )
        log("[PROBE] start DIS firmware readback probe（实验，只发读形态帧）")
        status("DIS 固件读回探测：准备中…")
        client.probeDisFirmwareReadback(listener: self) { result in
            Task { @MainActor [weak self] in self?.finishProbe(result) }
        }
    }

    private func finishProbe(_ result: Result<Void, Error>) {
        ota?.running = false
        switch result {
        case .success:
            ota?.percent = 100
            ota?.outcome = "探测结束 · 原始响应见报告"
            status("读回探测结束：请查看或分享报告")
            log("[PROBE] completed")
        case .failure(let error):
            ota?.outcome = "探测失败 · \(error.localizedDescription)"
            status("读回探测失败：\(error.localizedDescription)")
            log("[PROBE] failed: \(error.localizedDescription)")
        }
    }

    private func resetOTATimeEstimate() {
        otaStartedAt = Date()
        otaLastAt = nil
        otaLastPacket = 0
        otaSmoothedMsPerPacket = 0
    }

    /// 对应上游 `updateOtaRemainingTime`：按实际分包速率平滑估算剩余时间。
    private func otaRemainingText(packetIndex: Int, packetCount: Int) -> String {
        let now = Date()
        guard packetCount > 0, packetIndex < packetCount else {
            otaLastAt = now
            otaLastPacket = packetIndex
            return "00:00"
        }

        if let lastAt = otaLastAt, packetIndex > otaLastPacket {
            let completed = packetIndex - otaLastPacket
            let elapsedMs = now.timeIntervalSince(lastAt) * 1000
            if elapsedMs > 0, completed > 0 {
                let sample = elapsedMs / Double(completed)
                otaSmoothedMsPerPacket = otaSmoothedMsPerPacket <= 0
                    ? sample
                    : otaSmoothedMsPerPacket * 0.82 + sample * 0.18
            }
        }

        otaLastAt = now
        otaLastPacket = packetIndex

        var msPerPacket = otaSmoothedMsPerPacket
        if msPerPacket <= 0, packetIndex >= 3, let started = otaStartedAt {
            let totalMs = now.timeIntervalSince(started) * 1000
            if totalMs > 0 { msPerPacket = totalMs / Double(packetIndex) }
        }
        guard msPerPacket > 0 else { return "计算中" }

        let remaining = max(0, msPerPacket * Double(packetCount - packetIndex))
        let totalSeconds = max(1, Int((remaining + 999) / 1000))
        let hours = totalSeconds / 3600
        let minutes = totalSeconds % 3600 / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private struct FirmwareJob {
        let title: String
        let tft: Bool
        let bytes: Data
    }

    private func firmwareJob(_ kind: FirmwareKind) throws -> FirmwareJob {
        switch kind {
        case .stock:
            return try assetJob(FirmwareLibrary.stockAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.stockSha256(for: selectedFirmware),
                                size: FirmwareLibrary.disEncryptedSize(for: selectedFirmware),
                                title: "\(selectedFirmware) 原厂固件")
        case .speed:
            guard supportsSpeedFirmware else { throw FlashError.unsupported("当前车型暂无独立的 DIS 解速固件") }
            let title: String
            switch true {
            case FirmwareLibrary.isNzMixProfile(selectedFirmware): title = "NZMIX 第三方显示固件 V1.3.14"
            case FirmwareLibrary.isVzMixProfile(selectedFirmware): title = "VZ MIX v3.2.7 解速固件"
            case FirmwareLibrary.isMz1Profile(selectedFirmware): title = "MZ1 30 v2.0.4 解速 + KW 固件"
            default: title = "\(selectedFirmware) 速度解锁固件"
            }
            return try assetJob(FirmwareLibrary.speedAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.speedSha256(for: selectedFirmware),
                                size: FirmwareLibrary.disEncryptedSize(for: selectedFirmware),
                                title: title)
        case .f2zRescue:
            return try assetJob(FirmwareLibrary.rescueAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.rescueSha256(for: selectedFirmware),
                                size: FirmwareLibrary.disEncryptedSize(for: selectedFirmware),
                                title: "F2Z救砖固件")
        case .pBreath:
            guard supportsLighting else { throw FlashError.unsupported("灯效固件仅适用于 MZMIX2024") }
            return try assetJob(FirmwareLibrary.lightingFirmwareAsset,
                                sha: FirmwareLibrary.lightingFirmwareSha256,
                                size: FirmwareLibrary.lightingFirmwareEncryptedSize,
                                title: "DIS 菜单配套固件 v14 TFT R4")
        case .mz3Toggle:
            guard supportsMz3SpeedToggle else { throw FlashError.unsupported("可控速度显示固件仅用于 MZ3 30") }
            return try assetJob(FirmwareLibrary.mz3ToggleAsset,
                                sha: FirmwareLibrary.mz3ToggleSha256,
                                size: FirmwareLibrary.mz3ToggleEncryptedSize,
                                title: "MZ3 30 可控速度显示固件")
        case .mz3TftEgg:
            guard supportsMz3SpeedToggle else { throw FlashError.unsupported("彩蛋 TFT 固件仅用于 MZ3 30") }
            return try assetJob(FirmwareLibrary.mz3TftEggAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.mz3TftEggSha256(for: selectedFirmware),
                                size: FirmwareLibrary.mz3TftEggEncryptedSize(for: selectedFirmware),
                                title: "MZ3 30 TFT 彩蛋功能固件 v607", tft: true)
        case .mzMixTftMenu:
            guard supportsLighting else { throw FlashError.unsupported("菜单固件仅适用于 MZMIX2024") }
            return try assetJob(FirmwareLibrary.mzMixTftMenuAsset,
                                sha: FirmwareLibrary.mzMixTftMenuSha256,
                                size: FirmwareLibrary.mzMixTftMenuEncryptedSize,
                                title: "MZMIX2024 TFT 菜单固件 v19.4", tft: true)
        case .nzMixBoost:
            guard showsNzMixBoost else { throw FlashError.unsupported("该固件仅用于 NZMIX") }
            return try assetJob(FirmwareLibrary.nzMixBoostAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.nzMixBoostSha256(for: selectedFirmware),
                                size: FirmwareLibrary.disEncryptedSize(for: selectedFirmware),
                                title: "NZMIX \(FirmwareLibrary.nzMixBoostLabel)")
        case .tftStock:
            guard hasTFT else { throw FlashError.unsupported("当前方案没有内置 TFT 固件") }
            return try assetJob(FirmwareLibrary.tftAsset(for: selectedFirmware),
                                sha: FirmwareLibrary.tftSha256(for: selectedFirmware),
                                size: FirmwareLibrary.tftEncryptedSize(for: selectedFirmware),
                                title: "\(selectedFirmware) TFT 原厂固件", tft: true)
        case .customDIS:
            guard let firmware = customDIS else { throw FlashError.unsupported("尚未选择自定义 DIS 固件") }
            // 生成的 F2Z DIS 2401 灯效包只适用于 F2z 110 Max。
            if firmware.name.hasPrefix("F2Z110MAX_DIS2401_"),
               !FirmwareLibrary.isF2z110MaxProfile(selectedFirmware) {
                throw FlashError.unsupported("F2Z DIS 2401 灯效包仅适用于 F2z 110 Max，已阻止写入")
            }
            return FirmwareJob(title: firmware.name, tft: false, bytes: firmware.bytes)
        case .customTFT:
            guard let firmware = customTFT else { throw FlashError.unsupported("尚未选择自定义 TFT 固件") }
            guard !FirmwareLibrary.isRemovedTftFirmware(sha256: firmware.sha256) else {
                throw FlashError.unsupported("该开机动画固件已被禁用")
            }
            return FirmwareJob(title: firmware.name, tft: true, bytes: firmware.bytes)
        }
    }

    private func assetJob(
        _ name: String?,
        sha: String?,
        size: Int?,
        title: String,
        tft: Bool = false
    ) throws -> FirmwareJob {
        guard let name, let sha, let size else {
            throw FlashError.unsupported("当前方案缺少固件资源")
        }
        guard let url = FirmwareLibrary.assetURL(name) else {
            throw FlashError.missingAsset(name)
        }
        let data = try Data(contentsOf: url)
        guard data.count == size else { throw FlashError.sizeMismatch(name) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == sha.lowercased() else { throw FlashError.hashMismatch(name) }
        return FirmwareJob(title: title, tft: tft, bytes: data)
    }

    enum FlashError: LocalizedError {
        case unsupported(String)
        case missingAsset(String)
        case sizeMismatch(String)
        case hashMismatch(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let text): return text
            case .missingAsset(let name): return "内置固件缺失：\(name)"
            case .sizeMismatch(let name): return "内置固件大小不正确：\(name)"
            case .hashMismatch(let name): return "内置固件 SHA-256 不匹配：\(name)"
            }
        }
    }

    // MARK: - F2Z 110 Max DIS 2401 lighting package

    /// 由内置版本六底包生成灯效包，填入「本地 DIS」槽位，随后走原有双确认写入流程。
    func generateF2ZLightingFirmware(_ config: F2ZFirmwareGenerator.Config) {
        guard FirmwareLibrary.isF2z110MaxProfile(selectedFirmware) else {
            alertMessage = "F2Z 灯效包仅适用于 F2z 110 Max / DIS 2401。"
            return
        }
        if let serial = identity?.serial, !serial.hasPrefix("0KDK") {
            alertMessage = "当前连接车辆不是 0KDK F2z 110 Max，已停止生成灯效包。"
            return
        }
        do {
            guard let url = FirmwareLibrary.assetURL(FirmwareLibrary.f2zLightingBaseAsset) else {
                throw FlashError.missingAsset(FirmwareLibrary.f2zLightingBaseAsset)
            }
            let base = [UInt8](try Data(contentsOf: url))
            let result = try F2ZFirmwareGenerator.generate(base: base, config: config)
            customDIS = LocalFirmware(name: result.fileName, sha256: result.sha256, bytes: Data(result.bytes))
            log("[F2Z LIGHTING] generated name=\(result.fileName) size=\(result.bytes.count) "
                + "sha256=\(result.sha256) config=\(result.summary)")
            status("已填入 F2z 110 Max DIS 2401 灯效包；按原版双确认流程写入")
            alertMessage = "目标车型：F2z 110 Max（0KDK）/ DIS 2401 半彩屏\n"
                + "文件：\(result.fileName)\n"
                + "大小：\(result.bytes.count) B\n"
                + "配置：\(result.summary)\n\n"
                + "此包不适用于 F2z 110 v865 或其他车型 / 屏幕版本。"
                + "写入前请再次核对实车型号，并准备原厂恢复固件。"
        } catch {
            status("生成灯效包失败：\(error.localizedDescription)")
            alertMessage = "生成灯效包失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Handle light

    func sendHandleColor() {
        guard canFlash else {
            alertMessage = isAuthenticated ? "已有操作正在执行" : "车辆尚未完成 Encryption2 认证"
            return
        }
        let red = UInt8((lightColor >> 16) & 0xFF)
        let green = UInt8((lightColor >> 8) & 0xFF)
        let blue = UInt8(lightColor & 0xFF)
        let white: UInt8 = (lightColor & 0xFFFFFF) == 0xFFFFFF ? 255 : 0
        let rgba: [UInt8] = [red, green, blue, white]
        status("正在将两侧 RGB 灯条设为 \(lightHex)…")
        log("[RGB] \(lightHex) \(rgba.map { String(format: "%02x", $0) }.joined())")
        client.setHandleRgbColors(rgb1: rgba, rgb2: rgba) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    self.status("\(self.lightHex) 灯条指令已发送")
                case .failure(let error):
                    self.status("RGB 灯条写入失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Independent lighting (MZMIX2024)

    func reloadLighting() {
        guard supportsLighting else { return }
        guard isAuthenticated else {
            alertMessage = "车辆尚未完成 Encryption2 认证"
            return
        }
        guard !lightingBusy, ota?.running != true else { return }
        lightingBusy = true
        status("正在读取灯效配置…")
        client.readLighting { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lightingBusy = false
                switch result {
                case .success(let settings):
                    self.applyLightingSettings(settings)
                    self.status("灯效配置已读取")
                    self.log("[灯光] 读取 P=\(LightingProtocol.modeName(settings.parking.mode))"
                        + " / 行车=\(LightingProtocol.modeName(settings.running.mode))")
                case .failure(let error):
                    self.status("读取灯效失败：\(error.localizedDescription)。请确认已写入 DIS v14 TFT R4 固件")
                }
            }
        }
    }

    func applyLighting(zone: Int, mode: Int, red: Int, green: Int, blue: Int,
                       secondRed: Int, secondGreen: Int, secondBlue: Int, strobeHz: Int) {
        guard canEditLighting else {
            alertMessage = "请先完成车辆认证并等待当前操作结束"
            return
        }
        let state = LightingProtocol.State(zone: zone, mode: mode, red: red, green: green, blue: blue,
                                           secondRed: secondRed, secondGreen: secondGreen, secondBlue: secondBlue,
                                           strobeHz: strobeHz)
        lightingBusy = true
        status("正在写入\(LightingProtocol.zoneName(zone))…")
        client.setLighting(state) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lightingBusy = false
                switch result {
                case .success(let settings):
                    self.applyLightingSettings(settings)
                    self.status("\(LightingProtocol.zoneName(zone))已收到固件回执")
                    self.log("[灯光] \(LightingProtocol.zoneName(zone)) → "
                        + "\(LightingProtocol.modeName(state.mode)) "
                        + String(format: "#%02X%02X%02X / #%02X%02X%02X · %d Hz",
                                 red, green, blue, secondRed, secondGreen, secondBlue, strobeHz))
                case .failure(let error):
                    self.status("写入灯效失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func resetLighting(zone: Int) {
        guard canEditLighting else { return }
        lightingBusy = true
        client.resetLighting(zone: zone) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lightingBusy = false
                switch result {
                case .success(let settings):
                    self.applyLightingSettings(settings)
                    self.status("\(LightingProtocol.zoneName(zone))已恢复默认")
                case .failure(let error):
                    self.status("恢复默认失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func lightingState(_ zone: Int) -> LightingProtocol.State? {
        zone == LightingProtocol.running ? lightingRunning : lightingParking
    }

    private func applyLightingSettings(_ settings: LightingProtocol.Settings) {
        lightingParking = settings.parking
        lightingRunning = settings.running
    }

    // MARK: - MZMIX2024 display cap (DIS 0xF7)

    func refreshDisplayCap() {
        guard supportsDisplayCap else { return }
        guard isAuthenticated else {
            alertMessage = "车辆尚未完成 Encryption2 认证"
            return
        }
        guard canToggleDisplayCap else { return }
        displayCapBusy = true
        status("正在读取速度显示上限状态…")
        client.readDisplayCap { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.displayCapBusy = false
                switch result {
                case .success(let enabled):
                    self.displayCapEnabled = enabled
                    self.status(enabled ? "25 km/h 数字显示上限已取消" : "当前限制为 25 km/h 数字显示")
                    self.log("[DISPLAY CAP] read enabled=\(enabled)")
                case .failure(let error):
                    self.displayCapEnabled = nil
                    self.status("读取显示上限失败：\(error.localizedDescription)。请确认已写入 DIS v14 TFT R4 固件")
                }
            }
        }
    }

    func setDisplayCap(_ enabled: Bool) {
        guard canToggleDisplayCap else { return }
        displayCapBusy = true
        status(enabled ? "正在取消 25 km/h 数字显示上限…" : "正在恢复 25 km/h 数字显示上限…")
        client.setDisplayCap(enabled) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.displayCapBusy = false
                switch result {
                case .success(let actual):
                    self.displayCapEnabled = actual
                    self.status(actual ? "已取消 25 km/h 数字显示上限（车辆重启后关闭）" : "已恢复 25 km/h 数字显示上限")
                    self.log("[DISPLAY CAP] set enabled=\(actual)，独立回读一致")
                case .failure(let error):
                    self.status("切换显示上限失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - MZ3 30 speed display toggle (DIS 0xFE)

    func refreshMz3SpeedToggle() {
        guard supportsMz3SpeedToggle else { return }
        guard isAuthenticated else {
            alertMessage = "车辆尚未完成 Encryption2 认证"
            return
        }
        guard !mz3SpeedBusy, ota?.running != true else { return }
        mz3SpeedBusy = true
        client.readMz3SpeedToggle { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mz3SpeedBusy = false
                switch result {
                case .success(let state):
                    self.mz3SpeedUnlocked = state.unlocked
                    self.mz3SpeedRaw = state.rawValue
                    self.log(String(format: "[MZ3 SPEED] read DIS[0xFE]=0x%04X unlocked=%@",
                                    state.rawValue, state.unlocked ? "true" : "false"))
                case .failure(let error):
                    self.mz3SpeedUnlocked = nil
                    self.mz3SpeedRaw = nil
                    self.status("读取速度显示状态失败：\(error.localizedDescription)。"
                        + "请确认已写入可控速度显示固件")
                }
            }
        }
    }

    func setMz3SpeedUnlock(_ unlock: Bool) {
        guard canToggleMz3Speed else { return }
        mz3SpeedBusy = true
        status(unlock ? "正在开启真实速度显示…" : "正在恢复原厂 25 km/h 表显…")
        client.setMz3SpeedToggle(unlocked: unlock) { result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mz3SpeedBusy = false
                switch result {
                case .success(let state):
                    self.mz3SpeedUnlocked = state.unlocked
                    self.mz3SpeedRaw = state.rawValue
                    self.status(state.unlocked ? "速度显示已解锁（掉电保持）" : "已恢复原厂 25 km/h 表显")
                    self.log(String(format: "[MZ3 SPEED] set unlocked=%@ DIS[0xFE]=0x%04X",
                                    state.unlocked ? "true" : "false", state.rawValue))
                case .failure(let error):
                    self.status("切换速度显示失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Helpers

    func status(_ text: String) {
        statusText = text
    }

    func log(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = LogLine(time: formatter.string(from: Date()), text: text)
        logLines.append(line)
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
    }

    private func maskedSerial(_ serial: String) -> String {
        serial.count >= 4 ? "****" + serial.suffix(4) : "****"
    }
}

// MARK: - VehicleBleClient.Listener

extension VehicleHandshakeModel: VehicleBleClient.Listener {
    nonisolated func onStatus(_ message: String) {
        Task { @MainActor in self.status(message) }
    }

    nonisolated func onLog(_ message: String) {
        Task { @MainActor in self.log(message) }
    }

    nonisolated func onIdentity(_ identity: VehicleBleClient.Identity) {
        Task { @MainActor in
            self.identity = identity
            self.applyFirmwareForVehicle(identity.serial)
            self.log("车辆身份 serial=\(self.maskedSerial(identity.serial)) len=\(identity.serial.count) "
                + "model=\(VehicleModelCatalog.displayName(identity.serial) ?? "未匹配") "
                + "profile=\(FirmwareLibrary.profile(forSerial: identity.serial) ?? "无")")
            self.phase = .ready
            if FirmwareLibrary.profile(forSerial: identity.serial) == nil {
                self.log("该车型暂无内置固件方案，仅支持连接、配对与诊断")
            }
            self.status("已识别 \(self.maskedSerial(identity.serial))；\(identity.savedKey ? "车端存有密码" : "车端无保存密码")")
            self.attemptStoredLogin()
        }
    }

    nonisolated func onAuthenticated() {
        Task { @MainActor in
            self.isAuthenticated = true
            self.phase = .authenticated
            if self.supportsLighting { self.reloadLighting() }
            if self.supportsMz3SpeedToggle { self.refreshMz3SpeedToggle() }
        }
    }

    nonisolated func onDisconnected(_ reason: String) {
        Task { @MainActor in
            self.resetConnection(reason)
        }
    }
}

// MARK: - OTA listeners

extension VehicleHandshakeModel: VehicleBleClient.DisOtaListener, VehicleBleClient.TftOtaListener {
    nonisolated func onStage(_ message: String) {
        Task { @MainActor in
            self.ota?.stage = message
            self.status(message)
            self.log("[OTA] \(message)")
        }
    }

    nonisolated func onProgress(percent: Int, packetIndex: Int, packetCount: Int) {
        Task { @MainActor in
            self.ota?.percent = percent
            self.ota?.packetIndex = packetIndex
            self.ota?.packetCount = packetCount
            let eta = self.otaRemainingText(packetIndex: packetIndex, packetCount: packetCount)
            self.ota?.stage = "\(packetIndex)/\(packetCount) 块 · 预计剩余 \(eta)"
        }
    }
}

// MARK: - Readback probe listener (experimental)

extension VehicleHandshakeModel: VehicleBleClient.ReadbackProbeListener {
    nonisolated func onProbeStage(_ message: String) {
        Task { @MainActor in
            self.ota?.stage = message
            self.status(message)
            self.log("[PROBE] \(message)")
        }
    }

    nonisolated func onProbeProgress(stepIndex: Int, stepCount: Int) {
        Task { @MainActor in
            self.ota?.percent = stepCount > 0 ? stepIndex * 100 / stepCount : 0
            self.ota?.packetIndex = stepIndex
            self.ota?.packetCount = stepCount
        }
    }
}
