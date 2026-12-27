import SwiftUI

struct CertificateManagerView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @State private var confirmInstall = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusCard
                    fingerprintCard
                    certificatePortalCard
                    instructionsCard
                    mobileInstructionsCard
                    warningCard
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
        .alert("安装并信任 PacketLens 根证书？", isPresented: $confirmInstall) {
            Button("安装并信任") {
                model.installRootCertificate()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("macOS 可能请求管理员权限。安装此根证书后，iNet 可解密 HTTPS 流量。请勿把根证书私钥分享给他人。")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: model.certificateTrusted ? [Theme.green, Theme.teal] : [Theme.orange, Theme.red],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: model.certificateTrusted ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text("HTTPS 根证书")
                    .font(.system(size: 18, weight: .bold))
                Text("动态签发站点证书，是解密 HTTPS 明文的前提")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("完成") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(18)
        .background(Theme.sidebarBackground)
    }

    private var statusCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.certificateTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(model.certificateTrusted ? Theme.green : Theme.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.certificateTrusted ? "根证书已安装并信任" : "根证书尚未被系统信任")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.certificateTrusted
                     ? "HTTP 抓包无需证书。系统已信任 PacketLens Root CA，接入代理后 HTTPS 请求可以解密为明文。"
                     : "HTTP 抓包无需证书。需要解密 HTTPS 时，请点击“安装并信任根证书”，或导出证书后导入钥匙串并设为始终信任。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(14)
        .background(
            (model.certificateTrusted ? Theme.green : Theme.orange).opacity(0.08),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder((model.certificateTrusted ? Theme.green : Theme.orange).opacity(0.22), lineWidth: 0.5)
        )
    }

    private var fingerprintCard: some View {
        SectionCard(title: "证书信息") {
            VStack(alignment: .leading, spacing: 8) {
                DetailInfoRow(label: "名称", value: "PacketLens Root CA")
                DetailInfoRow(label: "SHA-256", value: model.certificateFingerprint.isEmpty ? "生成中…" : model.certificateFingerprint, monospaced: true)
                DetailInfoRow(label: "位置", value: model.certificateAuthority.rootCertificatePEMURL.path, monospaced: true)
            }
        }
    }

    private var instructionsCard: some View {
        SectionCard(title: "使用步骤") {
            VStack(alignment: .leading, spacing: 10) {
                step(number: "1", text: "点击工具栏“开始抓包”，确认代理监听在 \(model.listeningAddressSummary)。")
                step(number: "2", text: "HTTP 抓包无需证书；需要解密 HTTPS 时，再安装并信任 PacketLens Root CA。")
                step(number: "3", text: "在工具栏或设置中启用系统代理，也可将 App/终端手动指向该代理。")
                step(number: "4", text: "若目标 App 使用证书固定导致 TLS 握手失败，在流量列表右键域名选择“禁用 SSL 代理”，该域名将改用 CONNECT 隧道。")
                step(number: "5", text: "手机抓包请先在设置 > 本地代理中开启「局域网设备（手机抓包）」，然后在手机浏览器打开证书安装页。")
            }
        }
    }

    private var mobileInstructionsCard: some View {
        SectionCard(title: "手机抓包") {
            VStack(alignment: .leading, spacing: 10) {
                step(number: "1", text: "Mac 与手机连接同一 Wi-Fi，在设置 > 本地代理中选择「局域网设备（手机抓包）」并开始抓包。手机代理地址不能填写 127.0.0.1。")

                if let endpoint = model.preferredLANProxyEndpoint {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi")
                            .foregroundStyle(Theme.accent)
                        Text("手机 Wi-Fi 代理服务器填 \(endpoint)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Button("复制") {
                            model.copyToPasteboard(endpoint)
                        }
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(9)
                    .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if !model.configuration.allowLANConnections {
                        Text("当前仍是仅本机监听。请先在「设置 > 本地代理」中选择「局域网设备（手机抓包）」，手机才能连接。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("开启局域网模式后，这里会显示 Mac 的局域网 IP 和端口。若 macOS 防火墙弹窗，请允许 iNet 接收传入连接。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                step(number: "2", text: "如果只抓 HTTP，到这里即可直接抓包，不需要装证书。需要解密 HTTPS 时，在手机浏览器打开 \(model.certificatePortalURL)，按提示安装 PacketLens Root CA。也可以点击「导出 CER…」通过 AirDrop 发送到手机。")
                step(number: "3", text: "iOS 安装描述文件后，到「设置 > 通用 > 关于本机 > 证书信任设置」开启 PacketLens Root CA 的完全信任。")
                step(number: "4", text: "Android 在「设置 > 安全 > 加密与凭据 > 安装证书 > CA 证书」中安装。Android 7+ 的部分 App 默认不信任用户 CA，HTTPS 可能仍会失败。")

                HStack(spacing: 8) {
                    Button("导出 CER…") {
                        model.exportRootCertificate()
                    }
                    Text("未安装证书时，HTTPS 通常只能看到 CONNECT 隧道，无法查看解密正文。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
    }

    private var certificatePortalCard: some View {
        SectionCard(title: "手机 HTTPS 装证书") {
            VStack(alignment: .leading, spacing: 10) {
                Text("HTTP 抓包不需要安装证书。只有需要解密 HTTPS 时，才在手机浏览器打开下面的 IP:端口 地址，安装 PacketLens Root CA。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 14) {
                    if let image = QRCodeRenderer.image(for: model.certificatePortalURL) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 92, height: 92)
                            .padding(6)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.subtleFill)
                            .frame(width: 104, height: 104)
                            .overlay(Image(systemName: "qrcode").font(.system(size: 30)).foregroundStyle(.secondary))
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        Text(model.certificatePortalURL)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        if let endpoint = model.preferredLANProxyEndpoint {
                            Text("手机 Wi-Fi 代理服务器同样填写：\(endpoint)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            Button("复制地址") {
                                model.copyToPasteboard(model.certificatePortalURL)
                            }
                            .controlSize(.small)
                            Button("打开安装页") {
                                if let url = URL(string: model.certificatePortalURL) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .controlSize(.small)
                            Button("刷新地址") {
                                model.refreshLANAddresses()
                            }
                            .controlSize(.small)
                        }
                    }
                    Spacer()
                }

                if !model.configuration.allowLANConnections {
                    Text("当前为仅本机监听。手机装证书前，请先在设置 > 本地代理中开启「局域网设备（手机抓包）」。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("仅 HTTPS 解密需要该证书。iOS 还需到「设置 > 通用 > 关于本机 > 证书信任设置」开启完全信任。Android 7+ 的部分 App 默认不信任用户 CA。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var warningCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("安全说明")
                    .font(.system(size: 12, weight: .semibold))
                Text("根证书私钥仅保存在本机 Application Support 目录，权限为 0600。信任该根证书意味着本机上的应用可以用它签发任意站点证书，请仅在开发调试环境使用，不要共享私钥或证书目录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(12)
        .background(Theme.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("打开目录") {
                model.openCertificateDirectory()
            }
            Button("复制 PEM") {
                model.copyRootCertificatePEM()
            }
            Button("导出 CER") {
                model.exportRootCertificate()
            }
            Button("清理站点证书") {
                model.clearLeafCertificates()
            }
            Spacer()
            if !model.certificateTrusted {
                Button {
                    confirmInstall = true
                } label: {
                    if model.certificateBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("安装并信任根证书", systemImage: "lock.shield.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.orange)
                .disabled(model.certificateBusy)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(Theme.sidebarBackground)
    }

    private func step(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(number)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.accent)
                .frame(width: 20, height: 20)
                .background(Theme.accent.opacity(0.12), in: Circle())
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
