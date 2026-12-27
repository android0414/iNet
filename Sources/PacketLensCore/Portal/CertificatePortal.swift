import CryptoKit
import Foundation

public struct CertificatePortalResponse: Sendable {
    public let statusCode: Int
    public let reason: String
    public let headers: [HTTPHeader]
    public let body: Data

    public init(statusCode: Int, reason: String, headers: [HTTPHeader], body: Data) {
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
    }
}

public enum CertificatePortal {
    public static let canonicalHost = "packetlens.local"
    public static let installURL = "http://packetlens.local/ssl"
    public static let profileURL = "http://packetlens.local/ssl/ios"
    public static let androidCertificateURL = "http://packetlens.local/ssl/android"

    private static let acceptedHosts: Set<String> = [
        "packetlens.local",
        "www.packetlens.local",
        "ca.packetlens.local",
        "proxy.packetlens"
    ]

    public static func matches(
        target: ResolvedRequestTarget,
        configurationPort: UInt16? = nil
    ) -> Bool {
        guard target.scheme.lowercased() == "http" else { return false }
        let normalized = normalizeHost(target.host)
        if acceptedHosts.contains(normalized) {
            return true
        }
        if let configurationPort, configurationPort > 0, target.port == configurationPort {
            if ["127.0.0.1", "localhost", "::1"].contains(normalized) {
                return true
            }
            return LANAddressResolver.sharedIPv4Addresses().contains { $0.address == normalized }
        }
        return false
    }

    public static func response(
        requestHead: ParsedHTTPRequestHead,
        target: ResolvedRequestTarget,
        userAgent: String?,
        certificateDER: Data?,
        configurationPort: UInt16? = nil
    ) -> CertificatePortalResponse? {
        guard matches(target: target, configurationPort: configurationPort) else { return nil }

        let method = requestHead.method.uppercased()
        guard method == "GET" || method == "HEAD" else {
            return textResponse(
                statusCode: 405,
                reason: "Method Not Allowed",
                message: "证书安装页仅支持 GET 或 HEAD 请求。",
                extraHeaders: [HTTPHeader(name: "Allow", value: "GET, HEAD")]
            )
        }

        let path = normalizedPath(target.originFormPath)
        if path.isEmpty || path == "/" {
            return redirectResponse(location: installURL)
        }

        guard path == "/ssl" || path.hasPrefix("/ssl/") else {
            return textResponse(statusCode: 404, reason: "Not Found", message: "未找到证书安装资源。")
        }

        guard let certificateDER, !certificateDER.isEmpty else {
            return textResponse(
                statusCode: 503,
                reason: "Service Unavailable",
                message: "根证书尚未生成。请先在 Mac 上打开 iNet 并开始抓包。"
            )
        }

        switch path {
        case "/ssl/ios", "/ssl/profile", "/ssl/mobileconfig":
            return mobileConfigResponse(certificateDER: certificateDER)
        case "/ssl/android", "/ssl/ca.cer", "/ssl/cert", "/ssl/cer":
            return androidCertificateResponse(certificateDER: certificateDER, method: method)
        case "/ssl/ca.pem", "/ssl/pem":
            return pemResponse(certificateDER: certificateDER, method: method)
        case "/ssl":
            let agent = (userAgent ?? "").lowercased()
            if agent.contains("iphone") || agent.contains("ipad") || agent.contains("ipod") || agent.contains("ios") {
                return mobileConfigResponse(certificateDER: certificateDER)
            }
            return portalHTMLResponse(certificateDER: certificateDER, method: method)
        default:
            return textResponse(statusCode: 404, reason: "Not Found", message: "未找到证书安装资源。")
        }
    }

    public static func makeMobileConfig(certificateDER: Data) throws -> Data {
        let fingerprint = sha256Hex(certificateDER)
        let suffix = String(fingerprint.prefix(12))
        let certificatePayload: [String: Any] = [
            "PayloadCertificateFileName": "PacketLensRootCA.cer",
            "PayloadContent": certificateDER,
            "PayloadDescription": "安装 PacketLens Root CA，用于 HTTPS 调试。",
            "PayloadDisplayName": "PacketLens Root CA",
            "PayloadIdentifier": "com.packetlens.app.ca.\(suffix)",
            "PayloadType": "com.apple.security.root",
            "PayloadUUID": deterministicUUID(seed: "certificate:\(fingerprint)"),
            "PayloadVersion": 1
        ]
        let profile: [String: Any] = [
            "PayloadContent": [certificatePayload],
            "PayloadDescription": "PacketLens HTTPS 调试根证书。安装后请到证书信任设置中开启完全信任。",
            "PayloadDisplayName": "PacketLens Root CA",
            "PayloadIdentifier": "com.packetlens.app.profile.\(suffix)",
            "PayloadOrganization": "PacketLens",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": deterministicUUID(seed: "profile:\(fingerprint)"),
            "PayloadVersion": 1
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    private static func mobileConfigResponse(certificateDER: Data) -> CertificatePortalResponse? {
        guard let body = try? makeMobileConfig(certificateDER: certificateDER) else {
            return textResponse(statusCode: 500, reason: "Internal Server Error", message: "无法生成 iOS 证书描述文件。")
        }
        return CertificatePortalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: "application/x-apple-aspen-config"),
                HTTPHeader(name: "Content-Disposition", value: "inline; filename=\"PacketLensRootCA.mobileconfig\""),
                HTTPHeader(name: "Cache-Control", value: "no-store"),
                HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "ios-profile")
            ],
            body: body
        )
    }

    private static func androidCertificateResponse(certificateDER: Data, method: String) -> CertificatePortalResponse {
        _ = method
        return CertificatePortalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: "application/x-x509-ca-cert"),
                HTTPHeader(name: "Content-Disposition", value: "attachment; filename=\"PacketLensRootCA.cer\""),
                HTTPHeader(name: "Cache-Control", value: "no-store"),
                HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "android-ca")
            ],
            body: certificateDER
        )
    }

    private static func pemResponse(certificateDER: Data, method: String) -> CertificatePortalResponse {
        let body = Data(pemText(for: certificateDER).utf8)
        return CertificatePortalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: "application/x-pem-file; charset=utf-8"),
                HTTPHeader(name: "Content-Disposition", value: "attachment; filename=\"PacketLensRootCA.pem\""),
                HTTPHeader(name: "Cache-Control", value: "no-store"),
                HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "pem")
            ],
            body: body
        )
    }

    private static func portalHTMLResponse(certificateDER: Data, method: String) -> CertificatePortalResponse {
        let fingerprint = sha256Hex(certificateDER).uppercased()
            .chunked(into: 2)
            .joined(separator: ":")
        let html = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
          <title>iNet 证书安装</title>
          <style>
            :root { color-scheme: dark; }
            * { box-sizing: border-box; }
            body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; background: #070b16; color: #f1f5f9; padding: 24px; }
            .card { max-width: 640px; margin: 0 auto; background: #111a2e; border: 1px solid #28364f; border-radius: 18px; padding: 22px; box-shadow: 0 18px 50px rgba(0,0,0,.35); }
            h1 { margin: 0 0 8px; font-size: 24px; }
            p { color: #a7b6cc; line-height: 1.65; margin: 8px 0; }
            .badge { display: inline-block; padding: 4px 10px; border-radius: 999px; background: rgba(45,212,191,.13); color: #5eead4; font-size: 12px; font-weight: 700; margin-bottom: 10px; }
            .btn { display: block; margin: 12px 0; padding: 13px 16px; border-radius: 12px; text-decoration: none; font-weight: 700; text-align: center; }
            .primary { background: #3b82f6; color: white; }
            .secondary { background: #17243b; border: 1px solid #334867; color: #e2e8f0; }
            code { background: #0b1220; border: 1px solid #26344c; padding: 2px 6px; border-radius: 6px; color: #bfdbfe; word-break: break-all; }
            .fingerprint { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 11px; color: #8294ad; word-break: break-all; }
            ol { color: #b9c6d8; line-height: 1.7; padding-left: 22px; }
          </style>
        </head>
        <body>
          <div class="card">
            <span class="badge">PacketLens Root CA</span>
            <h1>安装 iNet HTTPS 根证书</h1>
            <p>HTTP 抓包不需要安装证书。只有要解密 HTTPS 明文时，才需要安装并信任 PacketLens Root CA。</p>
            <a class="btn primary" href="/ssl/ios">安装 iOS / iPadOS 描述文件</a>
            <a class="btn secondary" href="/ssl/android">下载 Android CA 证书（CER）</a>
            <a class="btn secondary" href="/ssl/ca.pem">下载 PEM 证书</a>
            <ol>
              <li>iPhone / iPad：安装描述文件后，到「设置 &gt; 通用 &gt; 关于本机 &gt; 证书信任设置」开启 PacketLens Root CA 的完全信任。</li>
              <li>Android：在「设置 &gt; 安全 &gt; 加密与凭据 &gt; 安装证书 &gt; CA 证书」中安装。Android 7+ 的部分 App 默认不信任用户 CA。</li>
              <li>完成后回到抓包页面，HTTPS 请求即可在 iNet 中查看解密正文。</li>
            </ol>
            <p>证书 SHA-256 指纹</p>
            <p class="fingerprint">\(fingerprint)</p>
          </div>
        </body>
        </html>
        """
        return CertificatePortalResponse(
            statusCode: 200,
            reason: "OK",
            headers: [
                HTTPHeader(name: "Content-Type", value: "text/html; charset=utf-8"),
                HTTPHeader(name: "Cache-Control", value: "no-store"),
                HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "portal")
            ],
            body: Data(html.utf8)
        )
    }

    private static func redirectResponse(location: String) -> CertificatePortalResponse {
        CertificatePortalResponse(
            statusCode: 302,
            reason: "Found",
            headers: [
                HTTPHeader(name: "Location", value: location),
                HTTPHeader(name: "Content-Type", value: "text/plain; charset=utf-8"),
                HTTPHeader(name: "Cache-Control", value: "no-store"),
                HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "redirect")
            ],
            body: Data("Redirecting to \(location)\n".utf8)
        )
    }

    private static func textResponse(
        statusCode: Int,
        reason: String,
        message: String,
        extraHeaders: [HTTPHeader] = []
    ) -> CertificatePortalResponse {
        var headers = extraHeaders
        headers.append(HTTPHeader(name: "Content-Type", value: "text/plain; charset=utf-8"))
        headers.append(HTTPHeader(name: "Cache-Control", value: "no-store"))
        headers.append(HTTPHeader(name: "X-PacketLens-Certificate-Portal", value: "error"))
        return CertificatePortalResponse(
            statusCode: statusCode,
            reason: reason,
            headers: headers,
            body: Data(message.utf8)
        )
    }

    private static func normalizedPath(_ originFormPath: String) -> String {
        let path = originFormPath.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        let normalized = path.lowercased()
        if normalized == "/" { return "/" }
        return normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
    }

    private static func normalizeHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            value = String(value.dropFirst().dropLast())
        }
        while value.hasSuffix("."), value.count > 1 {
            value.removeLast()
        }
        return value
    }

    private static func pemText(for certificateDER: Data) -> String {
        let base64 = certificateDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(base64)\n-----END CERTIFICATE-----\n"
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func deterministicUUID(seed: String) -> String {
        var bytes = Array(SHA256.hash(data: Data(seed.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        return "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20).prefix(12))"
    }
}

private extension String {
    func chunked(into size: Int) -> [String] {
        guard size > 0, !isEmpty else { return [] }
        var chunks: [String] = []
        var index = startIndex
        while index < endIndex {
            let end = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            chunks.append(String(self[index..<end]))
            index = end
        }
        return chunks
    }
}
