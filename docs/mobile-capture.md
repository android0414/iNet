# 手机抓包与局域网调试

iNet 0.3.56 默认开启「局域网设备（手机抓包）」监听模式。手机可以通过同一 Wi-Fi 手动配置 HTTP 代理，将流量转发到 Mac 上的 PacketLens。HTTP 抓包无需在手机上安装证书，只有需要解密 HTTPS 正文时才安装 PacketLens Root CA。

## 为什么手机抓不到流量

PacketLens 默认开启局域网监听并绑定 `0.0.0.0:9090`。如果把监听范围切换成了「仅本机」，代理就只会监听 `127.0.0.1:9090`。这个地址是设备自身的回环地址。

- 在 Mac 上，`127.0.0.1` 代表 Mac 自己。
- 在手机上填写 `127.0.0.1`，手机会连接手机自己，无法到达 Mac。
- 手机必须填写 Mac 的 Wi-Fi 或以太网 IPv4 地址，例如 `192.168.x.x`，并且 PacketLens 需要处于「局域网设备（手机抓包）」监听模式。

如果手机填写了 Mac 的 IP 但仍然抓不到，常见原因包括 PacketLens 仍只监听 `127.0.0.1`、macOS 防火墙拦截、手机与 Mac 不在同一网络、路由器开启客户端隔离，或者 9090 端口被其他程序占用。

## 开始前的检查

1. 确认 Mac 和手机连接同一个 Wi-Fi，或有线 Mac 与手机 Wi-Fi 位于同一可互访局域网。
2. 确认路由器没有开启 AP 隔离、客户端隔离或访客网络隔离。
3. 确认手机代理端口与 PacketLens 设置中的端口一致。如果 9090 已被其他程序占用，请把 iNet 改为 9091 等其他端口。
4. 确认 PacketLens「设置 > 本地代理」中监听范围为「局域网设备（手机抓包）」，该选项默认已开启。
5. 记录设置页显示的「手机代理地址」，格式为 `Mac局域网IP:端口`。界面会提供复制按钮。
6. 启动应用后默认会自动开始抓包。首次启用局域网监听时，如果 macOS 防火墙弹出允许传入连接的提示，请允许 PacketLens。

可以在 Mac 终端确认监听状态。

```bash
# 应看到 *:9090 或 0.0.0.0:9090，而不是 127.0.0.1:9090
lsof -nP -iTCP:9090 -sTCP:LISTEN
```

## iPhone 与 iPad 配置

### 1. 配置 Wi-Fi 代理

1. 打开「设置 > Wi-Fi」，点击当前 Wi-Fi 右侧的 i 按钮。
2. 滑到底部，把「配置代理」改为「手动」。
3. 「服务器」填写 PacketLens 设置页显示的 Mac 局域网 IP。不要填写 `127.0.0.1`。
4. 「端口」填写 PacketLens 的端口，默认是 `9090`。
5. 保存后访问 `https://example.com` 测试。

iOS 的 Wi-Fi 代理只作用于 Wi-Fi 网络。使用蜂窝网络时不会使用该代理。若开启了 iCloud 专用代理，部分请求可能绕过本地代理，测试时可暂时关闭专用代理。

### 2. 安装根证书

只有安装并信任 PacketLens Root CA，PacketLens 才能解密 HTTPS 正文。

1. 手机配置好代理后，可以直接扫描 PacketLens 设置页「HTTPS 证书安装页」旁的二维码，或在 Safari 打开 `http://Mac局域网IP:端口/ssl`，也可以在「HTTPS 根证书」页扫描二维码/复制当前局域网地址。
2. 点击「安装 iOS / iPadOS 描述文件」，Safari 会下载并提示安装 PacketLens Root CA 描述文件。
3. 按提示允许安装描述文件。
4. 打开「设置 > 通用 > 关于本机 > 证书信任设置」。
5. 找到 PacketLens Root CA，开启「针对根证书启用完全信任」。

也可以点击「导出 CER…」通过 AirDrop 把 `PacketLensRootCA.cer` 发送到 iPhone 后手动安装。

完成后再访问 HTTPS 网站。没有完成完全信任时，HTTPS 站点会报证书错误，PacketLens 中通常只能看到 CONNECT 隧道。

## Android 配置

### 1. 配置 Wi-Fi 代理

1. 打开「设置 > Wi-Fi」，长按当前 Wi-Fi 或进入 Wi-Fi 详情。
2. 把代理改为「手动」。
3. 主机名填写 PacketLens 设置页显示的 Mac 局域网 IP。
4. 端口填写 PacketLens 端口，默认是 `9090`。
5. 保存后访问 `https://example.com` 测试。

不同品牌 Android 的设置路径略有差异。部分 Android 系统只允许在已连接 Wi-Fi 上保存代理，保存后需要重新连接 Wi-Fi。

### 2. 安装根证书

1. 手机配置好代理后，在浏览器打开 `http://Mac局域网IP:端口/ssl`，点击「下载 Android CA 证书（CER）」。
2. 打开「设置 > 安全 > 加密与凭据 > 安装证书 > CA 证书」。
3. 选择刚下载的 `PacketLensRootCA.cer` 并完成安装。
4. 在「设置 > 安全 > 加密与凭据 > 信任的凭据 > 用户」中确认 PacketLens Root CA 已存在。

Android 7 及以上版本默认只信任系统根证书。普通 App 即使安装了用户 CA，也可能不信任它。此时 HTTP 流量仍可抓取，HTTPS 可能表现为 CONNECT 隧道或 TLS 握手失败。需要对测试包显式配置 `network_security_config` 信任用户证书，或使用支持用户 CA 的浏览器和测试环境。

## 证书固定与特殊 App

- 即使根证书已安装并受信任，启用证书固定（Certificate Pinning）的 App 仍可能拒绝 PacketLens 动态签发的站点证书。
- 可在 PacketLens 设置中把对应域名加入「SSL 不拦截域名」，或在流量列表右键域名选择「禁用 SSL 代理」。这些域名会改用 CONNECT 隧道转发，无法查看 HTTPS 明文正文。
- 某些 App 不使用系统代理设置，或者使用自定义网络栈。此类 App 需要专项网络配置，无法仅靠 Wi-Fi 手动代理完整捕获。

## 仍然抓不到的排查顺序

| 现象 | 优先检查 | 处理 |
| --- | --- | --- |
| 手机访问网页完全无响应或提示无法连接代理 | PacketLens 是否监听 `0.0.0.0` | 在设置中确认监听范围为「局域网设备（手机抓包）」，该模式默认开启 |
| 手机填了 `127.0.0.1` | 手机代理服务器地址 | 改为 PacketLens 设置页显示的 Mac 局域网 IP |
| Mac 本机能抓，手机不能抓 | macOS 防火墙 | 在「系统设置 > 网络 > 防火墙」中允许 PacketLens 接收传入连接 |
| 手机和 Mac 都有网络但互相不可达 | Wi-Fi 或路由器隔离 | 关闭访客网络、AP 隔离和客户端隔离，确认两台设备在同一子网 |
| iNet 启动失败并提示端口被占用 | 9090 被其他程序占用 | 更换 PacketLens 端口，同时修改手机代理端口 |
| HTTP 能抓，HTTPS 只有 CONNECT 隧道 | 手机未安装或未信任 PacketLens Root CA | 按 iOS 或 Android 章节安装并信任根证书 |
| 个别 App 的 HTTPS 失败 | 证书固定或 Android 用户 CA 限制 | 将该域名设为 SSL 不拦截，或使用允许用户 CA 的测试包 |
| 手机使用蜂窝网络时无流量 | iOS 与 Android 的手动代理通常只作用于 Wi-Fi | 连接与 Mac 相同的 Wi-Fi，或等后续版本提供远程设备接入 |

## 测试结束后清理

1. 在手机 Wi-Fi 设置中关闭手动代理。
2. 在 iOS 的「设置 > 通用 > VPN 与设备管理」或 Android 的「用户凭据」中移除 PacketLens Root CA。
3. 在 PacketLens 中停止抓包。
4. 如果 PacketLens 启动了 Mac 系统代理，停止抓包时会自动关闭。

仅在可信的测试设备和测试网络中使用 PacketLens 根证书，不要把根证书私钥或证书目录分享给他人。

### 上游 TLS 握手偶发失败时的重试

部分上游站点在 SecureTransport 握手阶段偶发返回 `-50 (errSecParam)`。iNet 会换一条连接自动重试最多 5 次，并保留系统信任链校验；如果仍失败，可在请求列表右键该域名选择「禁用 SSL 代理」改用隧道。
