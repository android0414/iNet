import AppKit
import PacketLensCore
import SwiftUI

/// 工具菜单里的「更改代理端口」窗口。
/// 抓包运行中修改端口会自动停掉旧监听并在新端口重启，同时更新系统代理与手机提示地址。
struct ProxyPortView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var portText = ""
    @State private var errorText: String?
    @FocusState private var portFieldFocused: Bool

    private var parsedPort: UInt16? {
        guard let value = UInt16(portText), value >= 1 else { return nil }
        return value
    }

    private var isValid: Bool { parsedPort != nil }

    private var portChanged: Bool { parsedPort != model.configuration.port }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    currentStatusCard
                    editorCard
                    addressPreviewCard
                    hintCard
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panelBackground)
        .focusEffectDisabled()
        .onAppear {
            portText = String(model.configuration.port)
            portFieldFocused = true
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(0.16))
                Image(systemName: "number.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text("更改代理端口")
                    .font(.system(size: 17, weight: .bold))
                Text("自定义 iNet 监听端口，手机与 Mac 客户端都使用该端口连接代理")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(18)
        .background(Theme.sidebarBackground)
    }

    private var currentStatusCard: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.isCapturing ? Theme.green : Color.secondary.opacity(0.45))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isCapturing ? "当前正在监听" : "当前未开始抓包")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(model.isCapturing ? "端口 \(String(model.currentProxyPort))" : "端口 \(String(model.configuration.port))（启动后生效）")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isCapturing {
                Text("修改端口会自动重启监听")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.orange)
            }
        }
        .padding(12)
        .background(Theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
    }

    private var editorCard: some View {
        SectionCard(title: "端口设置") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("监听端口")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    TextField("9090", text: $portText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .frame(width: 100)
                        .focused($portFieldFocused)
                        .accessibilityLabel("监听端口")
                        .onChange(of: portText) { _, newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(5))
                            if filtered != newValue {
                                portText = filtered
                                return
                            }
                            errorText = nil
                        }
                        .onSubmit {
                            apply()
                        }
                    Stepper("", value: Binding(
                        get: { Int(parsedPort ?? model.configuration.port) },
                        set: { newValue in
                            portText = String(min(65_535, max(1, newValue)))
                            errorText = nil
                        }
                    ), in: 1...65_535)
                    .labelsHidden()
                }

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.red)
                } else if !isValid {
                    Text("请输入 1–65535 之间的端口号。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.orange)
                } else if model.isReservedPort(parsedPort ?? 0) {
                    Text("警告：\(String(parsedPort ?? 0)) 属于系统保留端口，可能没有权限监听或影响系统服务。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.orange)
                }

                Text("常用替代端口：9091、9092、8888、8080。若 9090 被其他程序占用，可直接改用其他端口。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var addressPreviewCard: some View {
        SectionCard(title: "修改后的代理地址") {
            VStack(alignment: .leading, spacing: 7) {
                let port = parsedPort ?? model.currentProxyPort
                HStack(spacing: 8) {
                    Text("Mac 本机")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                    Text("\(model.localProxyHost):\(String(port))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Button("复制") {
                        model.copyToPasteboard("\(model.localProxyHost):\(String(port))")
                    }
                    .controlSize(.small)
                    Spacer()
                }
                if model.configuration.allowLANConnections {
                    ForEach(model.lanAddresses, id: \.self) { address in
                        HStack(spacing: 8) {
                            Text("手机代理")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .leading)
                            Text("\(address.address):\(String(port))")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .textSelection(.enabled)
                            Button("复制") {
                                model.copyToPasteboard("\(address.address):\(String(port))")
                            }
                            .controlSize(.small)
                            Spacer()
                        }
                    }
                    if model.lanAddresses.isEmpty {
                        Text("未检测到局域网 IPv4 地址，请确认 Wi-Fi 或以太网已连接。")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.orange)
                    }
                } else {
                    Text("当前为仅本机监听；如需手机抓包，请在设置中开启「局域网设备（手机抓包）」。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hintCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.icon)
            Text("修改端口后，请同步更新手机或客户端的代理设置；证书安装页地址也会随之变为新端口。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(10)
        .background(Theme.subtleFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("恢复默认 9090") {
                portText = "9090"
                errorText = nil
            }
            Spacer()
            Button("取消") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button("应用") {
                apply()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!isValid || !portChanged)
        }
        .padding(14)
    }

    private func apply() {
        guard let port = parsedPort else {
            errorText = "请输入 1–65535 之间的有效端口号。"
            return
        }
        let result = model.applyProxyPort(port)
        if result {
            dismiss()
        } else {
            errorText = model.lastError ?? "无法使用端口 \(String(port))，请更换其他端口后重试。"
            model.lastError = nil
        }
    }
}
