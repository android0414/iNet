import PacketLensCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var bypassText = ""
    @State private var portText = ""

    private var certificatePortalQRURL: String? {
        guard model.configuration.allowLANConnections,
              model.preferredLANProxyEndpoint != nil,
              !model.certificatePortalURL.contains("127.0.0.1"),
              !model.certificatePortalURL.contains("localhost") else {
            return nil
        }
        return model.certificatePortalURL
    }

    var body: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $model.appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)

                Text("「黑色风格」使用深色工作台与图标配色；「跟随系统」会随 macOS 外观切换。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("本地代理") {
                LabeledContent("监听范围") {
                    Picker("监听范围", selection: Binding(
                        get: { model.configuration.allowLANConnections ? "lan" : "local" },
                        set: { model.setLANAccessEnabled($0 == "lan") }
                    )) {
                        Text("仅本机").tag("local")
                        Text("局域网设备（手机抓包）").tag("lan")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    .disabled(model.isStarting)
                }
                LabeledContent("端口") {
                    TextField("", text: $portText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("端口")
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 90)
                        .disabled(model.isCapturing)
                        .onChange(of: portText) { _, newValue in
                            let filtered = String(newValue.filter(\.isNumber).prefix(5))
                            if filtered != newValue {
                                portText = filtered
                                return
                            }
                            if let port = UInt16(filtered), port > 0 {
                                model.configuration.port = port
                            }
                        }
                        .onSubmit {
                            if UInt16(portText) == nil || portText == "0" {
                                portText = String(model.configuration.port)
                            }
                        }
                }

                LabeledContent("手机代理服务器") {
                    VStack(alignment: .leading, spacing: 5) {
                        if let endpoint = model.detectedLANProxyEndpoint {
                            HStack(spacing: 8) {
                                Text(endpoint)
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                    .textSelection(.enabled)
                                Button("复制") {
                                    model.copyToPasteboard(endpoint)
                                }
                                .controlSize(.small)
                            }
                        } else {
                            Text("未检测到局域网 IPv4 地址，请确认 Wi-Fi 或以太网已连接")
                                .foregroundStyle(Theme.orange)
                        }
                        if !model.configuration.allowLANConnections {
                            Text("当前未开启局域网监听，手机暂不可连接")
                                .font(.caption)
                                .foregroundStyle(Theme.orange)
                        } else if model.lanProxyEndpoints.count > 1 {
                            ForEach(model.lanProxyEndpoints.dropFirst(), id: \.self) { endpoint in
                                HStack(spacing: 6) {
                                    Text(endpoint)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Button("复制") {
                                        model.copyToPasteboard(endpoint)
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                }

                LabeledContent("HTTPS 证书安装页") {
                    HStack(alignment: .center, spacing: 10) {
                        SettingsCertificateQRCodeView(url: certificatePortalQRURL)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(model.certificatePortalURL)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button("复制") {
                                    model.copyToPasteboard(model.certificatePortalURL)
                                }
                                .controlSize(.small)
                                if certificatePortalQRURL != nil {
                                    Text("手机扫码打开安装页")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                } else if !model.configuration.allowLANConnections {
                                    Text("开启局域网监听后可扫码")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.orange)
                                } else {
                                    Text("未检测到局域网 IP")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.orange)
                                }
                            }
                        }
                    }
                }

                LabeledContent("上游连接重试") {
                    Stepper(value: $model.configuration.upstreamRetryCount, in: 0...10) {
                        Text("\(model.configuration.upstreamRetryCount) 次")
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(minWidth: 42, alignment: .trailing)
                    }
                    .frame(width: 130)
                }
                Text("默认 0 次：上游连接失败时直接返回错误，不做任何内部重试或重发。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                LabeledContent("本机调试地址（仅 Mac 使用）") {
                    HStack(spacing: 8) {
                        Text(model.proxyAddress)
                            .font(.system(size: 10.8, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button("复制") {
                            model.copyToPasteboard(model.proxyAddress)
                        }
                        .controlSize(.small)
                    }
                }

                Text("默认开启局域网监听，手机可直接连接。手机需与 Mac 连接同一 Wi-Fi，Wi-Fi 代理服务器填写上方显示的局域网 IP，端口填写同一端口。HTTP 抓包无需证书；只有需要解密 HTTPS 时，才在手机上扫码或打开上面的 HTTPS 证书安装页。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("首次开启局域网监听时，如果 macOS 防火墙弹窗，请允许 iNet 接收传入连接。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("如果 9090 已被其他程序占用，请改用其他端口，并同步修改手机代理端口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if model.isCapturing {
                    Label("切换监听范围会自动重启代理；修改端口前需要先停止抓包", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("HTTPS 解密") {
                Toggle("启用 HTTPS 中间人解密", isOn: Binding(
                    get: { model.configuration.mitmEnabled },
                    set: { model.setSSLProxyingEnabled($0) }
                ))

                Text("HTTP 抓包不需要安装证书；只有需要解密 HTTPS 明文时，才需要安装并信任 PacketLens Root CA。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                LabeledContent("根证书状态") {
                    HStack(spacing: 6) {
                        Image(systemName: model.certificateTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .foregroundStyle(model.certificateTrusted ? Theme.green : Theme.orange)
                        Text(model.certificateTrusted ? "已安装并信任" : "尚未信任")
                            .foregroundStyle(model.certificateTrusted ? Theme.green : Theme.orange)
                    }
                }

                HStack(spacing: 8) {
                    Button("管理 HTTPS 证书…") {
                        model.openCertificateManager()
                    }
                    if !model.certificateTrusted {
                        Button("安装并信任") {
                            model.installRootCertificate()
                        }
                        .disabled(model.certificateBusy)
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("SSL 不拦截域名（每行一个，支持 *.example.com）")
                        .font(.system(size: 11.5, weight: .semibold))
                    TextEditor(text: $bypassText)
                        .font(.system(size: 11.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 88)
                        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        )
                    HStack {
                        Text("证书固定或解密失败的应用域名可加入此列表，改用 CONNECT 隧道转发。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("应用列表") {
                            model.updateMITMBypassHosts(bypassText)
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("系统代理") {
                LabeledContent("当前状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.systemProxyEnabled ? Theme.green : Color.secondary.opacity(0.5))
                            .frame(width: 7, height: 7)
                        Text(model.systemProxyEnabled ? "指向 \(model.proxyAddress)" : "未启用")
                            .foregroundStyle(model.systemProxyEnabled ? Theme.green : .secondary)
                    }
                }
                HStack(spacing: 8) {
                    if model.systemProxyEnabled {
                        Button("关闭系统代理") {
                            model.disableSystemProxy()
                        }
                        .disabled(model.systemProxyBusy)
                    } else {
                        Button("启用系统代理") {
                            model.enableSystemProxy()
                        }
                        .disabled(!model.isCapturing || model.systemProxyBusy)
                    }
                    if model.systemProxyBusy {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                }
                Text("启用后会配置所有已启用的网络服务。macOS 可能请求管理员权限。由本应用启用的系统代理会在停止抓包时自动关闭。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("流量捕获") {
                Picker("正文预览上限", selection: $model.configuration.captureBodyLimit) {
                    Text("128 KB").tag(128 * 1024)
                    Text("512 KB").tag(512 * 1024)
                    Text("1 MB").tag(1 * 1024 * 1024)
                    Text("2 MB").tag(2 * 1024 * 1024)
                }
                LabeledContent("请求体上限") {
                    Text("16 MB")
                        .foregroundStyle(.secondary)
                }
                Toggle("敏感信息自动遮罩", isOn: $model.maskSensitiveData)
                Text("遮罩仅影响界面与复制结果，不修改已经捕获的原始数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("插件") {
                LabeledContent("插件目录") {
                    Text(model.pluginDirectory.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.pluginDirectory.path)
                }
                HStack {
                    Button("打开插件目录") {
                        model.openPluginDirectory()
                    }
                    Button("管理插件…") {
                        model.openPluginCenter()
                    }
                    Spacer()
                }
            }

            Section("关于") {
                LabeledContent("版本") {
                    Text("iNet \(PacketLensMetadata.version)")
                }
                LabeledContent("作者") {
                    Text("\(PacketLensMetadata.authorName)（\(PacketLensMetadata.authorNameLatin)）")
                }
                LabeledContent("国籍") {
                    Text(PacketLensMetadata.authorNationality)
                }
                LabeledContent("邮箱") {
                    Link(PacketLensMetadata.authorEmail, destination: URL(string: "mailto:\(PacketLensMetadata.authorEmail)")!)
                }
                LabeledContent("抓包模式") {
                    Text("HTTP 明文 + HTTPS MITM 解密 + CONNECT 隧道")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("许可证") {
                    Text("MIT License · 免费开源")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 6)
        .focusEffectDisabled()
        .onAppear {
            bypassText = model.configuration.mitmBypassHosts.joined(separator: "\n")
            portText = String(model.configuration.port)
        }
    }
}


private struct SettingsCertificateQRCodeView: View {
    let url: String?

    var body: some View {
        Group {
            if let url, !url.isEmpty, let image = QRCodeRenderer.image(for: url) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 76, height: 76)
                    .padding(5)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    )
                    .accessibilityLabel("HTTPS 证书安装页二维码")
                    .help("手机扫码访问 HTTPS 证书安装页并下载证书")
            } else {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.subtleFill)
                    .frame(width: 86, height: 86)
                    .overlay {
                        VStack(spacing: 4) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(.tertiary)
                            Text("扫码需局域网")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .help("开启局域网监听并检测到局域网 IP 后生成二维码")
            }
        }
    }
}
