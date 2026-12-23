import SwiftUI
import NinebotDebugCore

/// 独立的「TFT 刷机」页：与「调试」页共用 BLE 连接，但页面、状态与日志分离。
/// 方案 A：BLE 读取仪表热点凭据 → 用户在系统设置手动入网 → 填 IP 后走 TCP。
struct TftFlasherView: View {
    @EnvironmentObject private var model: VehicleHandshakeModel
    @EnvironmentObject private var flasher: TftFlasherModel

    @State private var importFirmware = false
    @State private var importTheme = false
    @State private var showLog = false
    @State private var showFlashFirst = false
    @State private var showFlashSecond = false
    @State private var pendingDeleteSlot: Int?
    @State private var showBrowser = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    connectionCard
                    wifiCard
                    channelCard
                    firmwareCard
                    themeCard
                    logCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("TFT 刷机")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showLog = true } label: { Image(systemName: "text.alignleft") }
                }
            }
            .sheet(isPresented: $showLog) { TftLogSheet() }
            .sheet(isPresented: $showBrowser) { TftFileBrowserSheet() }
            .sheet(isPresented: $importFirmware) {
                FirmwareImporter(tft: true) { url in flasher.importFirmware(from: url) }
            }
            .sheet(isPresented: $importTheme) {
                FirmwareImporter(tft: false) { url in flasher.importTheme(from: url) }
            }
            .alert("提示", isPresented: Binding(
                get: { flasher.alertMessage != nil },
                set: { if !$0 { flasher.alertMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { flasher.alertMessage = nil }
            } message: {
                Text(flasher.alertMessage ?? "")
            }
            .alert("确认刷入 TFT 固件", isPresented: $showFlashFirst) {
                Button("下一步", role: .destructive) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFlashSecond = true }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(flashWarning)
            }
            .alert("最终安全确认", isPresented: $showFlashSecond) {
                Button("开始刷入", role: .destructive) { flasher.startFlash() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("确定立即通过 Wi-Fi \(flasher.host):\(flasher.port) 写入 \(flasher.firmware?.name ?? "固件") 吗？过程中务必保持供电、不要锁车、不要离开 Wi-Fi 范围。")
            }
            .confirmationDialog("删除主题槽位", isPresented: Binding(
                get: { pendingDeleteSlot != nil },
                set: { if !$0 { pendingDeleteSlot = nil } }
            ), titleVisibility: .visible) {
                if let slot = pendingDeleteSlot {
                    Button("删除槽位 #\(slot)", role: .destructive) {
                        flasher.deleteTheme(slot: slot)
                        pendingDeleteSlot = nil
                    }
                }
                Button("取消", role: .cancel) { pendingDeleteSlot = nil }
            } message: {
                Text("删除后该槽位主题立即失效，仪表可能回退内置主题。")
            }
        }
    }

    private var flashWarning: String {
        var lines: [String] = [
            "传输通道：Wi-Fi TCP \(flasher.host):\(flasher.port)",
            "目标板：TFT 彩屏（0x23 完整 4 分区 A/B 安全包）"
        ]
        if let firmware = flasher.firmware {
            lines.append("文件：\(firmware.name)（\(firmware.sizeLabel)）")
            lines.append("MD5：\(firmware.md5.prefix(16))…")
        }
        lines.append("")
        lines.append("刷机期间请务必：车辆静止、撑好支架、保持通电不锁车、手机保持亮屏。")
        return lines.joined(separator: "\n")
    }

    // MARK: - 连接状态

    private var connectionCard: some View {
        Card(title: "车辆连接", subtitle: flasher.connectionLabel) {
            HStack(spacing: 8) {
                StatusDot(color: flasher.isAuthenticated ? Theme.success : Theme.warning)
                Text(model.deviceLabel)
                    .font(.system(size: 14, weight: .medium))
                Spacer()
                Text(flasher.isAuthenticated ? "已认证" : "未认证")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("本页只负责 Wi-Fi 刷机与主题管理；扫描、配对、DIS/TFT 蓝牙写入仍在「调试」页。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Wi-Fi 凭据

    private var wifiCard: some View {
        Card(title: "车机 Wi-Fi 凭据", subtitle: "通过 BLE 读取仪表热点（reg 0xE3/0xEB/0xEF/0xF3）") {
            if let info = flasher.wifiInfo {
                VStack(alignment: .leading, spacing: 6) {
                    credentialRow("SSID", info.ssid.isEmpty ? "(空)" : info.ssid)
                    credentialRow("密码", info.password.isEmpty ? "(空)" : info.password)
                    credentialRow("IP", info.ip)
                    credentialRow("OTA 端口", String(info.otaPort))
                }
                .textSelection(.enabled)
                Text("请到 设置 → 无线局域网 手动加入上面的 SSID 并输入密码，连接成功后回到本页点「测试连通」。iOS 不支持 Wi-Fi Direct 自动直连，这一步必须手动完成。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("打开系统设置", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Text(flasher.wifiBusy ? "正在读取仪表热点信息…" : "尚未读取。请先确认仪表已开机、未锁车，且蓝牙已认证。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    flasher.readWifiInfo()
                } label: {
                    Label("从仪表读取 Wi-Fi 信息", systemImage: "wifi")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(!flasher.isAuthenticated || flasher.wifiBusy)
                if flasher.wifiBusy { ProgressView() }
            }
        }
    }

    private func credentialRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
        }
    }

    // MARK: - 通道

    private var channelCard: some View {
        Card(title: "Wi-Fi 通道", subtitle: "手动入网后填入仪表 IP，默认 192.168.1.1") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("车机 IP").font(.caption).foregroundStyle(.secondary)
                    TextField("192.168.1.1", text: $flasher.host)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { flasher.saveHost() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("OTA 端口").font(.caption).foregroundStyle(.secondary)
                    TextField("16868", text: $flasher.portText)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.numberPad)
                        .frame(width: 96)
                }
            }
            HStack(spacing: 10) {
                Button {
                    flasher.saveHost()
                    flasher.testConnection()
                } label: {
                    Label("测试连通", systemImage: "antenna.radiowaves.left.and.right")
                }
                .buttonStyle(.bordered)
                .disabled(flasher.probeBusy)
                if flasher.probeBusy { ProgressView() }
            }
            if let probeText = flasher.probeText {
                Text(probeText)
                    .font(.caption)
                    .foregroundStyle(probeText.hasPrefix("连接失败") ? Theme.accent : .secondary)
            }
        }
    }

    // MARK: - 固件

    private var firmwareCard: some View {
        Card(title: "固件刷写", subtitle: "TCP 16868 · BES2003 四分区 A/B 包（D2X5 容器）") {
            HStack(spacing: 10) {
                Button {
                    importFirmware = true
                } label: {
                    Label("选择本地 .bin", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.bordered)
                if flasher.isAuthenticated {
                    Text("已认证").font(.caption).foregroundStyle(Theme.success)
                } else {
                    Text("未认证").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let firmware = flasher.firmware {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(firmware.name) · \(firmware.sizeLabel)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("MD5 \(firmware.md5)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(firmware.partitions.joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if let flash = flasher.flash {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(flash.percent), total: 100)
                    HStack {
                        Text(flash.stage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if flash.packetCount > 0 {
                            Text("\(flash.packetIndex)/\(flash.packetCount) · \(flash.speedLabel)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let outcome = flash.outcome {
                        Text(outcome)
                            .font(.caption)
                            .foregroundStyle(flash.running ? .secondary : Theme.accent)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    showFlashFirst = true
                } label: {
                    Label("开始刷入", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(!flasher.canFlash)

                if flasher.isFlashing {
                    Button("取消", role: .destructive) { flasher.cancelFlash() }
                        .buttonStyle(.bordered)
                }
            }

            Text("固件必须是明文 D2X5 包（128 字节头 + ZIP 四分区 + .md5）。本页只做本地校验与传输，版本核验与配对仍在「调试」页。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - 主题

    private var themeCard: some View {
        Card(title: "外置主题", subtitle: "TCP/UDP 16869 · NTM1 容器 · 8 槽位 · 单包上限 1 MB") {
            HStack(spacing: 10) {
                Button {
                    flasher.refreshCatalog()
                } label: {
                    Label("刷新目录", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(flasher.catalogBusy || flasher.isFlashing)
                Button {
                    importTheme = true
                } label: {
                    Label("选择 .ntm", systemImage: "paintpalette")
                }
                .buttonStyle(.bordered)
                if flasher.catalogBusy || flasher.themeBusy { ProgressView() }
            }

            capacitySection

            if let theme = flasher.theme {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(theme.package.title) · \(theme.package.slug)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(theme.package.totalBytes), countStyle: .file)) · CRC32 \(String(format: "%08X", theme.package.fullCRC32))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Button {
                    flasher.uploadTheme(activate: true)
                } label: {
                    Label("上传并启用", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(flasher.themeBusy || flasher.isFlashing)
            }

            if let progress = flasher.themeProgress {
                Text(progress)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let catalog = flasher.catalog {
                Text("当前启用：\(flasher.activeStateLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(catalog.slots.filter { $0.used }, id: \.slot) { slot in
                    HStack(spacing: 10) {
                        Image(systemName: slot.slot == catalog.activeSlot ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(slot.slot == catalog.activeSlot ? Theme.success : Color(uiColor: .tertiaryLabel))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("#\(slot.slot) \(slot.title)")
                                    .font(.system(size: 13, weight: .medium))
                                if slot.isPendingPromotion {
                                    Text("试跑未转正")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Theme.warning.opacity(0.18)))
                                        .foregroundStyle(Theme.warning)
                                }
                            }
                            Text(flasher.slotStatusText(slot, activeSlot: catalog.activeSlot))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if slot.slot != catalog.activeSlot {
                            Button("切换") { flasher.selectTheme(slot: slot.slot) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(flasher.themeBusy || flasher.isFlashing)
                        }
                        Button(role: .destructive) {
                            pendingDeleteSlot = slot.slot
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(flasher.themeBusy || flasher.isFlashing || slot.slot == catalog.activeSlot)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    /// `/data` usage bar: theme bytes in accent, orphan leftovers in warning.
    @ViewBuilder
    private var capacitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let stat = flasher.fsStat {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(uiColor: .tertiarySystemFill))
                        Capsule()
                            .fill(Theme.accent.opacity(0.85))
                            .frame(width: geometry.size.width * stat.usedFraction)
                        Capsule()
                            .fill(Theme.warning)
                            .frame(width: geometry.size.width * stat.orphanFraction)
                            .offset(x: geometry.size.width * max(0, stat.miosFraction))
                    }
                }
                .frame(height: 8)
                if let summary = flasher.fsSummary {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Text("剩余 \(ByteCountFormatter.string(fromByteCount: Int64(stat.freeBytes), countStyle: .file)) · 块大小 \(stat.blockSize) B")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            } else {
                Text(flasher.catalogBusy ? "正在读取 /data 容量…" : "尚未读取 /data 容量（旧固件可能不支持）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    flasher.refreshFsStat()
                } label: {
                    Label("刷新容量", systemImage: "internaldrive")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(flasher.fsBusy || flasher.isFlashing)
                Button {
                    flasher.cleanOrphans()
                } label: {
                    Label("一键清理残留", systemImage: "trash.slash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(flasher.fsBusy || flasher.isFlashing)
                Button {
                    showBrowser = true
                    flasher.openDir("/data")
                } label: {
                    Label("/data 文件管理", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(flasher.isFlashing)
                if flasher.fsBusy { ProgressView() }
            }
            if let text = flasher.cleanupText {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(Theme.success)
            }
        }
    }

    // MARK: - 日志

    private var logCard: some View {
        Card(title: "本页日志", subtitle: "只记录 Wi-Fi 刷机与主题操作") {
            if flasher.logs.isEmpty {
                Text("暂无记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(flasher.logs.suffix(8)) { line in
                        LogRow(line: line)
                    }
                }
                Button("查看全部") { showLog = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

/// 车机 `/data` 文件浏览：只读浏览全部目录，仅 `/data/mios` 下的文件可删。
struct TftFileBrowserSheet: View {
    @EnvironmentObject private var flasher: TftFlasherModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: MthProtocol.FsEntry?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Text("当前路径")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(flasher.browserPath)
                            .font(.system(size: 11, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                    }
                    if flasher.browserPath != "/data" {
                        Button {
                            flasher.openParentDir()
                        } label: {
                            Label("返回上级", systemImage: "arrow.up.left")
                        }
                    }
                    Button {
                        flasher.openDir("/data/mios")
                    } label: {
                        Label("/data/mios 主题目录", systemImage: "paintpalette")
                    }
                }

                Section("条目") {
                    if flasher.browserBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在读取…").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if flasher.browserEntries.isEmpty {
                        Text("空目录").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(flasher.browserEntries) { entry in
                        row(entry)
                    }
                }

                if let text = flasher.browserText {
                    Section {
                        Text(text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Text("iOS 版只允许删除 /data/mios 下的文件；系统目录与 /data/mios 根目录保持只读，避免误删导致仪表异常。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .navigationTitle("车机 /data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        flasher.openDir(flasher.browserPath)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(flasher.browserBusy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("删除文件", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible) {
                if let entry = pendingDelete {
                    Button("删除 \(entry.name)", role: .destructive) {
                        flasher.deleteEntry(entry)
                        pendingDelete = nil
                    }
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("仅 /data/mios 下的文件可删除，正在使用的主题槽位会被车机拒绝。")
            }
        }
    }

    private func row(_ entry: MthProtocol.FsEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDir ? "folder" : "doc")
                .foregroundStyle(entry.isDir ? Theme.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 14, weight: .medium))
                Text("\(entry.tagText) · \(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if entry.isDir {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.isDir { flasher.openDir(entry.path) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if entry.isDeletable {
                Button(role: .destructive) {
                    pendingDelete = entry
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }
}

/// 独立日志页：只展示 TFT 刷机标签的日志，避免和「调试」页报告混在一起。
struct TftLogSheet: View {
    @EnvironmentObject private var flasher: TftFlasherModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if flasher.logs.isEmpty {
                        Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(flasher.logs) { LogRow(line: $0) }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("TFT 刷机日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
