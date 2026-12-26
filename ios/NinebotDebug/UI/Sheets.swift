import SwiftUI
import UIKit
import UniformTypeIdentifiers
import NinebotDebugCore

// MARK: - Disclaimer (Android SplashActivity)

struct DisclaimerView: View {
    let onAccept: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            VStack(spacing: 10) {
                Image(systemName: "scooter")
                    .font(.system(size: 52, weight: .regular))
                    .foregroundStyle(Theme.accent)
                Text("九号调试")
                    .font(.system(size: 26, weight: .bold))
                Text("DIS / TFT 仪表固件工具")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("免责声明").font(.headline)
                    Text("本工具用于个人设备调试与固件维护。固件写入可能导致仪表失效、车辆不可用或失去保修。")
                    Text("写入前请确认车辆型号、仪表方案和固件版本完全匹配。标注为“第三方用户上传固件”的文件由使用者自行确认来源、完整性和适用性。")
                    Text("因选错型号或写入不匹配固件造成的后果，由使用者自行承担。")
                    Text("App 只在蓝牙范围内与车辆通信，不上传任何数据。")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("关于倒卖与付费")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.warning)
                        Text("倒卖者的一切盈利行为与开发者无关；如果你是付费获取本工具或固件，说明你被中间商赚了差价。")
                            .font(.system(size: 14))
                            .foregroundStyle(.primary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .font(.system(size: 15))
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
            }

            Button {
                onAccept()
            } label: {
                Text("我已知晓并继续")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Log

struct LogSheet: View {
    @EnvironmentObject private var model: VehicleHandshakeModel
    @Environment(\.dismiss) private var dismiss
    @State private var showShare = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    if model.logLines.isEmpty {
                        Text("暂无记录").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(model.logLines) { LogRow(line: $0) }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("分享") { showShare = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [model.logText])
            }
        }
    }
}

// MARK: - F2Z 110 Max DIS 2401 lighting package maker

struct F2ZLightingMakerSheet: View {
    @EnvironmentObject private var model: VehicleHandshakeModel
    @Environment(\.dismiss) private var dismiss

    @State private var parkingMode = 2
    @State private var parkingShift = 3
    @State private var parkingColor = Color(hex: 0xFFFF69B4)
    @State private var runningEnabled = true
    @State private var runningMode = 2
    @State private var runningShift = 3
    @State private var runningColor = Color(hex: 0xFF87CEFA)
    @State private var displayEnabled = true

    private static let shifts: [(label: String, value: Int)] = [
        ("0.5 秒", 1), ("1 秒", 2), ("2 秒", 3), ("4 秒", 4), ("8 秒", 5)
    ]

    private var config: F2ZFirmwareGenerator.Config {
        F2ZFirmwareGenerator.Config(
            parkingMode: parkingMode,
            parkingShift: parkingShift,
            parkingColor: parkingColor.hexWord.map { $0 & 0xFFFFFF } ?? 0xFFFF69B4,
            runningEnabled: runningEnabled,
            runningMode: runningMode,
            runningShift: runningShift,
            runningColor: runningColor.hexWord.map { $0 & 0xFFFFFF } ?? 0xFF87CEFA,
            displayEnabled: displayEnabled
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    GroupBox("1 · 低 P 档灯") {
                        VStack(spacing: 12) {
                            modePicker(title: "灯效模式", selection: $parkingMode)
                            shiftPicker(title: "呼吸周期", selection: $parkingShift)
                            ColorPicker("主颜色", selection: $parkingColor, supportsOpacity: false)
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("2 · 正常行车灯") {
                        VStack(spacing: 12) {
                            Toggle("启用行车灯", isOn: $runningEnabled)
                            if runningEnabled {
                                modePicker(title: "灯效模式", selection: $runningMode)
                                shiftPicker(title: "呼吸周期", selection: $runningShift)
                                ColorPicker("主颜色", selection: $runningColor, supportsOpacity: false)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    GroupBox("3 · 速度显示与固件包") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("保持 2401 底包速度显示（默认）", isOn: $displayEnabled)
                            Text("关闭可恢复 25 km/h 显示限制。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(F2ZFirmwareGenerator.summary(config))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }

                    Text("生成的固件包只会填入「本地 DIS」槽位，仍需走原有双确认写入流程。仅适用于 F2z 110 Max（0KDK）/ DIS 2401。")
                        .font(.caption2)
                        .foregroundStyle(Theme.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        model.generateF2ZLightingFirmware(config)
                        dismiss()
                    } label: {
                        Text("生成灯效固件包")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("F2Z 110 Max 灯效包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func modePicker(title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            Text("常亮").tag(0)
            Text("呼吸").tag(2)
        }
        .pickerStyle(.segmented)
    }

    private func shiftPicker(title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(Self.shifts, id: \.value) { item in
                Text(item.label).tag(item.value)
            }
        }
        .pickerStyle(.menu)
    }
}

// MARK: - Colour

struct ColorSheet: View {
    @EnvironmentObject private var model: VehicleHandshakeModel
    @Environment(\.dismiss) private var dismiss

    private static let presets: [UInt32] = [
        0xFFFF40A0, 0xFF40E0FF, 0xFF7C4DFF,
        0xFF3DFF88, 0xFFFFF06A, 0xFFFFFFFF
    ]

    private var binding: Binding<Color> {
        Binding(
            get: { Color(hex: model.lightColor) },
            set: { model.lightColor = $0.hexWord ?? model.lightColor }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(hex: model.lightColor))
                    .frame(height: 90)
                    .overlay(
                        Text(model.lightHex)
                            .font(.system(size: 18, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                    )

                ColorPicker("选择颜色", selection: binding, supportsOpacity: false)
                    .font(.headline)

                HStack(spacing: 12) {
                    ForEach(Self.presets, id: \.self) { value in
                        Button {
                            model.lightColor = value
                        } label: {
                            Circle()
                                .fill(Color(hex: value))
                                .frame(width: 36, height: 36)
                                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                Button {
                    model.sendHandleColor()
                    dismiss()
                } label: {
                    Text("发送到两侧灯条")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(model.ota?.running == true)
            }
            .padding(20)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("灯条颜色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Independent lighting editor

struct LightingEditorSheet: View {
    let zone: Int
    let initial: LightingProtocol.State?

    @EnvironmentObject private var model: VehicleHandshakeModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Int
    @State private var color: Color
    @State private var secondColor: Color
    @State private var strobeHz: Int

    init(zone: Int, initial: LightingProtocol.State?) {
        self.zone = zone
        self.initial = initial
        let state = initial ?? LightingProtocol.defaultState(zone)
        _mode = State(initialValue: state.mode)
        _color = State(initialValue: Color(hex: state.rgb))
        _secondColor = State(initialValue: Color(hex: state.secondRgb))
        _strobeHz = State(initialValue: state.strobeHz)
    }

    private func components(_ value: Color) -> (red: Int, green: Int, blue: Int) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(value).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(color)
                            .frame(height: 72)
                            .overlay(Text("主色").foregroundStyle(.white).shadow(radius: 2))
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(secondColor)
                            .frame(height: 72)
                            .overlay(Text("第二色").foregroundStyle(.white).shadow(radius: 2))
                    }

                    Picker("模式", selection: $mode) {
                        Text("单色").tag(LightingProtocol.solid)
                        Text("爆闪").tag(LightingProtocol.strobe)
                        Text("呼吸").tag(LightingProtocol.breathing)
                        Text("双色交替").tag(LightingProtocol.alternating)
                        Text("彩虹").tag(LightingProtocol.rainbow)
                    }
                    .pickerStyle(.menu)

                    ColorPicker("主颜色", selection: $color, supportsOpacity: false)
                        .font(.headline)
                    ColorPicker("第二颜色", selection: $secondColor, supportsOpacity: false)
                        .font(.headline)

                    Stepper("爆闪频率：\(strobeHz) Hz", value: $strobeHz, in: 1...10)
                    Text("频率用于爆闪与双色交替；写入时会同时保留另一灯区的设置。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 12) {
                        Button("恢复默认") {
                            model.resetLighting(zone: zone)
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!model.canEditLighting)

                        Button {
                            let rgb = components(color)
                            let second = components(secondColor)
                            model.applyLighting(zone: zone, mode: mode,
                                                red: rgb.red, green: rgb.green, blue: rgb.blue,
                                                secondRed: second.red, secondGreen: second.green,
                                                secondBlue: second.blue, strobeHz: strobeHz)
                            dismiss()
                        } label: {
                            Text("写入车辆")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .disabled(!model.canEditLighting)
                    }
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(LightingProtocol.zoneName(zone))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - File picking

struct FirmwareImporter: UIViewControllerRepresentable {
    let tft: Bool
    let onPick: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .item], asCopy: true)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
