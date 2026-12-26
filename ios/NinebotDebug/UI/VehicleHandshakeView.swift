import SwiftUI
import UniformTypeIdentifiers
import NinebotDebugCore

struct VehicleHandshakeView: View {
    @EnvironmentObject private var model: VehicleHandshakeModel

    @State private var acceptedDisclaimer = false
    @State private var importDIS = false
    @State private var importTFT = false
    @State private var showColorSheet = false
    @State private var showLog = false
    @State private var prompt: FlashPrompt?
    @State private var showProfilePicker = false
    @State private var showLightingSheet = false
    @State private var showF2ZMaker = false
    @State private var lightingZone = LightingProtocol.parking
    @State private var showProbeConfirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    connectionCard
                    if !model.hits.isEmpty { resultsCard }
                    if let ota = model.ota { progressCard(ota) }
                    firmwareCard
                    writeCard
                    probeCard
                    customCard
                    if model.supportsLighting { lightingCard }
                    if model.supportsDisplayCap { displayCapCard }
                    if model.supportsMz3SpeedToggle { mz3SpeedCard }
                    lightCard
                    logCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("九号调试")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showLog = true
                    } label: {
                        Image(systemName: "text.alignleft")
                    }
                }
            }
            .sheet(isPresented: $showLog) { LogSheet() }
            .sheet(isPresented: $showColorSheet) { ColorSheet() }
            .sheet(isPresented: $showLightingSheet) {
                LightingEditorSheet(zone: lightingZone, initial: model.lightingState(lightingZone))
            }
            .sheet(isPresented: $showF2ZMaker) { F2ZLightingMakerSheet() }
            .sheet(isPresented: $importDIS) {
                FirmwareImporter(tft: false) { url in
                    model.importFirmware(from: url, tft: false)
                }
            }
            .sheet(isPresented: $importTFT) {
                FirmwareImporter(tft: true) { url in
                    model.importFirmware(from: url, tft: true)
                }
            }
            .confirmationDialog("固件型号", isPresented: $showProfilePicker, titleVisibility: .visible) {
                ForEach(FirmwareLibrary.profiles, id: \.self) { profile in
                    Button(profile) { model.selectedFirmware = profile }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("切换后，写入项会按该型号的固件库执行")
            }
            .alert(item: $prompt) { prompt in
                Alert(
                    title: Text(prompt.title),
                    message: Text(prompt.message),
                    primaryButton: .destructive(Text(prompt.confirmLabel)) {
                        if prompt.stage == .first {
                            let next = FlashPrompt(kind: prompt.kind, stage: .second)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                self.prompt = next
                            }
                        } else {
                            model.flash(prompt.kind)
                        }
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            .alert("确认读回探测", isPresented: $showProbeConfirm) {
                Button("开始探测", role: .destructive) { model.probeFirmwareReadback() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将向 DIS 板发送 66 条寄存器读请求（阳性对照 0x33/0xB1 + index 0x00–0x3F 扫描），每步最多等待 2 秒。\n\n只读不写，不发送任何 IAP 命令；全部原始响应会写入报告，用于判定寄存器空间是否存在 Flash 窗口。探测期间保持车辆上电。")
            }
            .alert("提示", isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { model.alertMessage = nil }
            } message: {
                Text(model.alertMessage ?? "")
            }
            .fullScreenCover(isPresented: Binding(
                get: { !acceptedDisclaimer },
                set: { acceptedDisclaimer = !$0 }
            )) {
                DisclaimerView(onAccept: { acceptedDisclaimer = true })
            }
        }
    }

    // MARK: - Connection

    private var phaseColor: Color {
        switch model.phase {
        case .authenticated: return Theme.success
        case .connecting, .scanning, .ready: return Theme.warning
        case .failed: return Theme.accent
        case .idle: return .secondary
        }
    }

    private var phaseLabel: String {
        switch model.phase {
        case .idle: return "未连接"
        case .scanning: return "扫描中"
        case .connecting: return "连接中"
        case .ready: return "已连接 · 未认证"
        case .authenticated: return "已认证"
        case .failed: return "已断开"
        }
    }

    private var connectionCard: some View {
        Card(title: "车辆", subtitle: model.statusText) {
            HStack(spacing: 8) {
                StatusDot(color: phaseColor)
                Text(phaseLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(phaseColor)
                Spacer()
                Text(model.deviceLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button {
                    model.scan(unfiltered: false)
                } label: {
                    Label("扫描车辆", systemImage: "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(model.isBusy)

                Button {
                    model.scan(unfiltered: true)
                } label: {
                    Label("无过滤", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
            }

            if model.identity != nil {
                HStack(spacing: 10) {
                    Button {
                        model.pair()
                    } label: {
                        Label(model.isPairing ? "配对中…" : "临时配对认证", systemImage: "key.horizontal")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.isAuthenticated ? Color.secondary : Theme.accent)
                    .disabled(model.isAuthenticated || model.isPairing || model.ota?.running == true)

                    Button(role: .destructive) {
                        model.disconnect()
                    } label: {
                        Text("断开")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if let identity = model.identity {
                    Text(identity.savedKey
                         ? "车端已保存 BLE 密码；本机钥匙串中的密钥会自动尝试认证。"
                         : "车端没有保存 BLE 密码，需要一次临时配对（通电后短按 P 键确认）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var resultsCard: some View {
        Card(title: "发现的设备", subtitle: "\(model.hits.count) 个 · 点按连接") {
            ForEach(model.hits) { hit in
                Button {
                    model.connect(hit)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bicycle")
                            .foregroundStyle(Theme.accent)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.modelLabel ?? hit.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("\(hit.name) · \(hit.rssi) dBm\(hit.isConnected ? " · 系统已连接" : "")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .disabled(!model.canSelectHit)
                Divider()
            }
        }
    }

    // MARK: - Firmware

    private var firmwareCard: some View {
        Card(title: "固件型号", subtitle: "扫描到已登记车型时会自动切换固件方案") {
            Button {
                guard model.ota?.running != true else { return }
                showProfilePicker = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.selectedFirmware)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(model.hasTFT ? "含 TFT 内置固件" : "无 TFT 内置固件")
                            .font(.caption)
                            .foregroundStyle(model.hasTFT ? .secondary : Theme.warning)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color(uiColor: .tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack {
                Text("基线 \(model.firmwareProfileLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private var writeCard: some View {
        Card(
            title: "固件写入",
            subtitle: model.isAuthenticated
                ? "两次确认；写入期间保持车辆上电"
                : "未认证：点击写入会提示先连接车辆"
        ) {
            operation(.stock, icon: "arrow.counterclockwise", title: "DIS · 原厂基线",
                      detail: "\(model.firmwareProfileLabel) · 恢复出厂显示固件")
            Divider()
            operation(.speed, icon: "speedometer", title: model.speedOperationTitle,
                      detail: model.speedOperationDetail,
                      destructive: true, badge: model.speedThirdPartyNote,
                      disabled: !model.supportsSpeedFirmware)
            if model.showsNzMixBoost {
                Divider()
                operation(.nzMixBoost, icon: "bolt.fill",
                          title: "DIS · NZMIX \(FirmwareLibrary.nzMixBoostLabel)",
                          detail: "第三方用户上传 · 尚未实车验证",
                          destructive: true, badge: "第三方用户上传固件")
            }
            if model.showsF2zRescue {
                Divider()
                operation(.f2zRescue, icon: "lifepreserver", title: "DIS · F2Z 救砖固件",
                          detail: "仅用于 F2z 110 被 MZ2024 引导层拒绝的情况", destructive: true)
            }
            if model.supportsLighting {
                Divider()
                operation(.pBreath, icon: "lightbulb", title: "DIS · 菜单配套固件 v14 TFT R4",
                          detail: "双色灯效 · 爆闪 1–10 Hz · 0xF7 显示上限 · 配套 TFT 菜单 v19.4",
                          destructive: true)
            }
            if model.supportsF2ZLighting {
                Divider()
                Button {
                    guard model.ota?.running != true else { return }
                    showF2ZMaker = true
                } label: {
                    OperationRow(icon: "lightbulb.led",
                                 title: "F2Z 110 Max 灯效固件包",
                                 detail: "DIS 2401 · 低 P 档灯与行车灯 · 生成后填入本地 DIS",
                                 badge: nil,
                                 destructive: false)
                }
                .buttonStyle(.plain)
                .disabled(model.ota?.running == true)
            }
            if model.supportsMz3SpeedToggle {
                Divider()
                operation(.mz3Toggle, icon: "speedometer", title: "DIS · MZ3 30 可控速度显示",
                          detail: "默认不解锁 · 刷入后可在上方开关实时切换", destructive: true)
                operation(.mz3TftEgg, icon: "sparkles", title: "TFT · MZ3 30 彩蛋功能 v607",
                          detail: "车机菜单新增「彩蛋功能」开关 · 需先刷可控速度 DIS", destructive: true)
            }
            if model.hasTFT {
                Divider()
                operation(.tftStock, icon: "display", title: model.tftTitle,
                          detail: "\(model.selectedFirmware) · 恢复内置 TFT 固件")
            } else {
                Text("当前方案没有内置 TFT 固件；TFT 写入已禁用")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
            }
            if model.supportsLighting {
                Divider()
                operation(.mzMixTftMenu, icon: "bolt.display", title: "TFT · MZMIX2024 菜单固件 v19.4",
                          detail: "电压/电流/功率 + 车辆设置 · 需配套 DIS v14 TFT R4", destructive: true)
                Text("设置菜单需 DIS v14 TFT R4 与 TFT v19.4 配套刷写，否则无法通讯。")
                    .font(.caption2)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private func operation(
        _ kind: VehicleHandshakeModel.FirmwareKind,
        icon: String,
        title: String,
        detail: String,
        destructive: Bool = false,
        badge: String? = nil,
        disabled: Bool = false
    ) -> some View {
        Button {
            guard model.ota?.running != true else { return }
            guard model.isAuthenticated else {
                model.alertMessage = "车辆尚未完成 Encryption2 认证，请先在上方连接并配对"
                return
            }
            prompt = FlashPrompt(kind: kind, stage: .first)
        } label: {
            OperationRow(icon: icon, title: title, detail: detail, badge: badge, destructive: destructive)
        }
        .buttonStyle(.plain)
        .disabled(model.ota?.running == true || disabled)
    }

    // MARK: - Experimental readback probe

    private var probeCard: some View {
        Card(title: "固件提取（实验）", subtitle: "读回探测：只发读形态帧，不写入固件") {
            Button {
                guard model.ota?.running != true else { return }
                guard model.isAuthenticated else {
                    model.alertMessage = "车辆尚未完成 Encryption2 认证，请先在上方连接并配对"
                    return
                }
                showProbeConfirm = true
            } label: {
                OperationRow(icon: "arrow.down.doc", title: "DIS · 固件读回探测",
                             detail: "验证 BLE 能否读回仪表固件 · 结果记录到报告")
            }
            .buttonStyle(.plain)
            .disabled(model.ota?.running == true)
            Text("实验功能·迭代2：阳性对照寄存器 0x33/0xB1 + 0x00–0x3F 扫描，共 66 步寄存器读；全程不发送 IAP BEGIN/WRITE/CRC/RESET。实车已证实读应答为 cmd 0x04 + index 回显。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Custom firmware

    private var customCard: some View {
        Card(title: "自定义固件", subtitle: "从文件导入，导入后同样走两次确认") {
            customRow(title: "DIS 固件", firmware: model.customDIS,
                      onPick: { importDIS = true },
                      onWrite: { prompt = FlashPrompt(kind: .customDIS, stage: .first) },
                      enabled: model.ota?.running != true && model.customDIS != nil)
            Divider()
            customRow(title: "TFT 固件", firmware: model.customTFT,
                      onPick: { importTFT = true },
                      onWrite: { prompt = FlashPrompt(kind: .customTFT, stage: .first) },
                      enabled: model.ota?.running != true && model.customTFT != nil)
        }
    }

    private func customRow(
        title: String,
        firmware: VehicleHandshakeModel.LocalFirmware?,
        onPick: @escaping () -> Void,
        onWrite: @escaping () -> Void,
        enabled: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if let firmware {
                Text("\(firmware.name) · \(firmware.sizeLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("SHA-256 \(firmware.sha256.prefix(20))…")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            } else {
                Text("未选择文件").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button("选择文件", action: onPick)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                Button("写入", action: onWrite)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .disabled(!enabled)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Light

    private var mz3SpeedCard: some View {
        Card(title: "MZ3 30 速度显示", subtitle: "DIS[0xFE] 可控开关 · 掉电保持") {
            Toggle(isOn: Binding(
                get: { model.mz3SpeedUnlocked ?? false },
                set: { model.setMz3SpeedUnlock($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("真实速度显示").font(.subheadline.weight(.medium))
                    Text(model.mz3SpeedUnlocked == nil
                         ? "尚未读取（需先刷入可控速度显示固件）"
                         : (model.mz3SpeedUnlocked == true ? "已解锁" : "原厂 25 km/h 表显"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!model.canToggleMz3Speed || model.mz3SpeedUnlocked == nil)
            HStack {
                Button("刷新") { model.refreshMz3SpeedToggle() }
                    .buttonStyle(.bordered)
                    .disabled(!model.canToggleMz3Speed)
                if model.mz3SpeedBusy { ProgressView().controlSize(.small) }
                Spacer()
                if let raw = model.mz3SpeedRaw {
                    Text(String(format: "DIS[0xFE]=0x%04X", raw))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            Text("提示：必须使用「可控速度显示固件」才生效，使用其他固件可能导致未知后果")
                .font(.caption2)
                .foregroundStyle(Theme.warning)
        }
    }

    private var displayCapCard: some View {
        Card(title: "MZMIX2024 速度显示", subtitle: "DIS[0xF7] · 需 DIS v14 TFT R4") {
            Toggle(isOn: Binding(
                get: { model.displayCapEnabled ?? false },
                set: { model.setDisplayCap($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("取消 25 km/h 数字显示上限").font(.subheadline.weight(.medium))
                    Text(model.displayCapEnabled == nil
                         ? "尚未读取车端状态"
                         : (model.displayCapEnabled == true ? "已取消上限 · 重启后关闭" : "当前限制为 25 km/h"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!model.canToggleDisplayCap || model.displayCapEnabled == nil)
            HStack {
                Button("读取状态") { model.refreshDisplayCap() }
                    .buttonStyle(.bordered)
                    .disabled(!model.canToggleDisplayCap)
                if model.displayCapBusy { ProgressView().controlSize(.small) }
                Spacer()
                Text("写入后独立回读")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text("仅改变仪表数字显示，不改变车辆实际速度；开启状态在车辆重启后恢复关闭。")
                .font(.caption2)
                .foregroundStyle(Theme.warning)
        }
    }

    private var lightingCard: some View {
        Card(title: "灯光设置", subtitle: "协议 v4 · P 档灯 / 行车灯 · 仅 MZMIX2024") {
            if model.lightingParking == nil || model.lightingRunning == nil {
                Text(model.lightingBusy ? "正在读取灯效配置…" : "尚未读取车端灯效")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                lightingRow(zone: LightingProtocol.parking, state: model.lightingParking)
                Divider()
                lightingRow(zone: LightingProtocol.running, state: model.lightingRunning)
            }
            HStack {
                Button("读取") { model.reloadLighting() }
                    .buttonStyle(.bordered)
                    .disabled(!model.canEditLighting)
                if model.lightingBusy { ProgressView().controlSize(.small) }
                Spacer()
                Text("设置仅本次开机有效")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func lightingRow(zone: Int, state: LightingProtocol.State?) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(hex: state?.rgb ?? 0xFF000000))
                    .frame(width: 25, height: 26)
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(hex: state?.secondRgb ?? 0xFF000000))
                    .frame(width: 25, height: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(LightingProtocol.zoneName(zone)).font(.subheadline.weight(.medium))
                Text(state.map { "\(LightingProtocol.modeName($0.mode)) · \($0.strobeHz) Hz" } ?? "未读取")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let state {
                    Text(String(format: "#%02X%02X%02X / #%02X%02X%02X",
                                state.red, state.green, state.blue,
                                state.secondRed, state.secondGreen, state.secondBlue))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button("调整") {
                lightingZone = zone
                showLightingSheet = true
            }
            .buttonStyle(.bordered)
            .disabled(!model.canEditLighting)
        }
    }

    private var lightCard: some View {
        Card(title: "灯条颜色", subtitle: "两侧 RGB 同时设置") {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hex: model.lightColor))
                    .frame(width: 46, height: 32)
                Text(model.lightHex)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                Spacer()
                Button("调整") { showColorSheet = true }
                    .buttonStyle(.bordered)
                Button("发送") { model.sendHandleColor() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(model.ota?.running == true)
            }
        }
    }

    // MARK: - Logs

    private var logCard: some View {
        Card(title: "报告", subtitle: "最近 \(min(model.logLines.count, 5)) 条") {
            if model.logLines.isEmpty {
                Text("暂无记录").font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.logLines.suffix(5)) { LogRow(line: $0) }
                }
            }
            Button("查看完整报告") { showLog = true }
                .buttonStyle(.bordered)
        }
    }

    private func progressCard(_ ota: VehicleHandshakeModel.OTAState) -> some View {
        Card(title: ota.outcome ?? ota.runningTitle, subtitle: ota.title) {
            if ota.running {
                ProgressView(value: Double(max(0, min(100, ota.percent))), total: 100)
                    .tint(Theme.accent)
            }
            Text(ota.stage)
                .font(.caption)
                .foregroundStyle(ota.outcome == nil ? .secondary : (ota.outcome?.contains("失败") == true ? Theme.accent : Theme.success))
            if ota.packetCount > 0 {
                Text("\(ota.percent)%  (\(ota.packetIndex)/\(ota.packetCount))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if !ota.running {
                Button("关闭") { model.dismissOTA() }
                    .buttonStyle(.bordered)
            }
        }
    }
}

// MARK: - Confirmation

private struct FlashPrompt: Identifiable {
    enum Stage { case first, second }
    let id = UUID()
    let kind: VehicleHandshakeModel.FirmwareKind
    let stage: Stage

    var title: String { stage == .first ? "确认写入固件" : "二次确认" }
    var confirmLabel: String { stage == .first ? "继续" : "确认写入" }

    var message: String {
        let target = targetLabel
        switch stage {
        case .first:
            var text = "目标：\(target)\n\n写入期间保持车辆上电，不要锁车或断开蓝牙。"
            if kind == .speed {
                text += "\n\n速度方案只修改仪表显示；第三方固件请自行确认来源、完整性和车型适配。"
            }
            if kind == .f2zRescue {
                text = "目标：DIS 板 0x01\n\n"
                    + "仅用于 F2Z 被 MZ2024 DIS 引导层拒绝 raw F2ZVCU 的情况。\n"
                    + "救砖包外层为 RAW MZMIXVC1，内部 F2Z v865 载荷保持不变。\n\n"
                    + "写入期间保持车辆上电，不要锁车或断开蓝牙。"
            }
            if kind == .pBreath {
                text = "目标：DIS 板 0x01\n\n"
                    + "MZMIX2024 / ACM32F403 / DIS v601\n"
                    + "写入 DIS 菜单配套固件 v14 TFT R4：5 种灯效模式、双 RGB、1–10 Hz 爆闪、0xF7 显示上限控制，"
                    + "并作为 TFT 菜单固件 v19.4 的配套 DIS（车辆设置通讯）。\n"
                    + "灯效设置仅本次开机有效。\n\n"
                    + "请确认本车仪表型号一致，写入期间保持车辆上电。"
            }
            if kind == .nzMixBoost {
                text = "目标：NZMIX DIS 仪表控制器\n\n"
                    + "第三方用户上传的「\(FirmwareLibrary.nzMixBoostLabel)」固件，尚未进行实车刷写验证。\n\n"
                    + "写入期间保持车辆上电，不要锁车或断开蓝牙。"
            }
            if kind == .mz3Toggle {
                text = "目标：MZ3 30 DIS 仪表控制器\n\n"
                    + "写入后可在 App 内实时切换是否解锁速度显示，默认不解锁；"
                    + "状态写入仪表非易失存储，掉电保持。\n\n"
                    + "写入期间保持车辆上电，不要锁车或断开蓝牙。"
            }
            if kind == .mz3TftEgg {
                text = "目标：MZ3 30 TFT 显示屏（v607 / v2.5.15）\n\n"
                    + "在车机「设置」菜单新增「彩蛋功能」开关，与 DIS[0xFE] 双向同步；"
                    + "需先刷入配套的可控速度显示 DIS 固件，否则开关不会生效。\n\n"
                    + "写入期间保持车辆上电，不要锁车或断开蓝牙。"
            }
            if kind == .mzMixTftMenu {
                text = "目标：MZMIX2024 TFT 板 0x23\n\n"
                    + "写入 TFT v341 菜单固件 v19.4：支持电压、电流、功率显示与车辆设置。\n"
                    + "必须配合 DIS v14 TFT R4 一起刷写，否则无法与设置菜单通讯。\n\n"
                    + "写入期间保持车辆上电，不要锁车或断开蓝牙。"
            }
            return text
        case .second:
            return "即将向 \(target) 写入固件。\n\n再次确认继续写入。"
        }
    }

    private var targetLabel: String {
        switch kind {
        case .tftStock, .customTFT, .mz3TftEgg, .mzMixTftMenu: return "TFT 板 0x23"
        default: return "DIS 板 0x01"
        }
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    var hexWord: UInt32? {
        let ui = UIColor(self)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (UInt32(red * 255) << 16) | (UInt32(green * 255) << 8) | UInt32(blue * 255)
    }
}
