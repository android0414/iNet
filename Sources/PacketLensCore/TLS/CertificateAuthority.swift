import CryptoKit
import Darwin
import Foundation
import Security

public enum CertificateFailure: Error, LocalizedError {
    case invalidHost(String)
    case opensslFailed(command: String, status: Int32, stderr: String)
    case identityImportFailed(OSStatus)
    case trustInstallFailed(String)
    case rootCertificateUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidHost(let host):
            return "无效的证书主机名：\(host)"
        case .opensslFailed(let command, let status, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "OpenSSL \(command) 失败（\(status)）" + (detail.isEmpty ? "" : "：\(detail)")
        case .identityImportFailed(let status):
            return "无法导入站点证书身份（\(status)）"
        case .trustInstallFailed(let message):
            return "安装根证书失败：\(message)"
        case .rootCertificateUnavailable:
            return "根证书尚未生成"
        }
    }
}

public final class CertificateAuthority: @unchecked Sendable {
    public let directoryURL: URL
    public let leafDirectoryURL: URL

    private let lock = NSLock()
    private var identityCache: [String: SecIdentity] = [:]
    private static let p12Passphrase = "packetlens-local-mitm"

    public init(directoryURL: URL? = nil) {
        let base = directoryURL ?? Self.defaultDirectory()
        self.directoryURL = base
        self.leafDirectoryURL = base.appendingPathComponent("Leaf", isDirectory: true)
    }

    public var rootCertificatePEMURL: URL {
        directoryURL.appendingPathComponent("PacketLensRootCA.pem")
    }

    public var rootCertificateDERURL: URL {
        directoryURL.appendingPathComponent("PacketLensRootCA.cer")
    }

    private var rootPrivateKeyURL: URL {
        directoryURL.appendingPathComponent("PacketLensRootCA.key")
    }

    public var rootCertificateExists: Bool {
        let fileManager = FileManager.default
        return fileManager.fileExists(atPath: rootCertificatePEMURL.path)
            && fileManager.fileExists(atPath: rootPrivateKeyURL.path)
    }

    public func ensureRootCA() throws {
        lock.lock()
        defer { lock.unlock() }
        try ensureRootCAUnlocked()
    }

    public func identity(for host: String) throws -> SecIdentity {
        let normalized = try normalizeHost(host)

        lock.lock()
        defer { lock.unlock() }
        try ensureRootCAUnlocked()

        if let cached = identityCache[normalized] {
            return cached
        }

        let hostHash = sha256Hex(normalized)
        let leafDirectory = leafDirectoryURL.appendingPathComponent(hostHash, isDirectory: true)
        let keyURL = leafDirectory.appendingPathComponent("leaf.key")
        let certURL = leafDirectory.appendingPathComponent("leaf.pem")
        let p12URL = leafDirectory.appendingPathComponent("leaf.p12")

        if isUsableLeafCertificate(certURL: certURL, keyURL: keyURL, p12URL: p12URL) {
            if let identity = try? importIdentity(from: p12URL) {
                identityCache[normalized] = identity
                return identity
            }
        }

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: leafDirectory)
        try fileManager.createDirectory(at: leafDirectory, withIntermediateDirectories: true)
        setPermissions(0o700, for: leafDirectory)

        let csrURL = leafDirectory.appendingPathComponent("leaf.csr")
        let extURL = leafDirectory.appendingPathComponent("leaf.ext")
        let csrName = sanitizedCommonName(normalized)
        let san = isIPAddress(normalized) ? "IP:\(normalized)" : "DNS:\(normalized)"
        let extensionText = """
        subjectAltName=\(san)
        basicConstraints=critical,CA:FALSE
        keyUsage=critical,digitalSignature,keyEncipherment
        extendedKeyUsage=serverAuth
        """
        try Data((extensionText + "\n").utf8).write(to: extURL, options: .atomic)

        let serial = randomSerial()
        try runOpenSSL(
            [
                "req", "-newkey", "rsa:2048", "-nodes",
                "-keyout", keyURL.path,
                "-out", csrURL.path,
                "-subj", "/CN=\(csrName)/O=PacketLens"
            ],
            workingDirectory: leafDirectory
        )
        try runOpenSSL(
            [
                "x509", "-req",
                "-in", csrURL.path,
                "-CA", rootCertificatePEMURL.path,
                "-CAkey", rootPrivateKeyURL.path,
                "-set_serial", serial,
                "-out", certURL.path,
                "-days", "365",
                "-extfile", extURL.path
            ],
            workingDirectory: leafDirectory
        )
        try runOpenSSL(
            [
                "pkcs12", "-export",
                "-out", p12URL.path,
                "-inkey", keyURL.path,
                "-in", certURL.path,
                "-certfile", rootCertificatePEMURL.path,
                "-passout", "pass:\(Self.p12Passphrase)"
            ],
            workingDirectory: leafDirectory
        )
        setPermissions(0o600, for: keyURL)
        setPermissions(0o600, for: p12URL)

        let identity = try importIdentity(from: p12URL)
        identityCache[normalized] = identity
        return identity
    }

    public func rootCertificateDER() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        try ensureRootCAUnlocked()
        if FileManager.default.fileExists(atPath: rootCertificateDERURL.path) {
            return try Data(contentsOf: rootCertificateDERURL)
        }
        try exportDERUnlocked()
        return try Data(contentsOf: rootCertificateDERURL)
    }

    public func exportRootCertificate(to destination: URL) throws {
        let data = try rootCertificateDER()
        try data.write(to: destination, options: .atomic)
    }

    public func fingerprintSHA256() throws -> String {
        let der = try rootCertificateDER()
        let digest = SHA256.hash(data: der)
        return digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public func isRootCertificateTrusted() -> Bool {
        guard let der = try? rootCertificateDER(),
              let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            return false
        }

        for domain in [SecTrustSettingsDomain.user, SecTrustSettingsDomain.admin] {
            var trustSettings: CFArray?
            let status = SecTrustSettingsCopyTrustSettings(certificate, domain, &trustSettings)
            guard status == errSecSuccess else { continue }
            guard let settings = trustSettings as? [[String: Any]], !settings.isEmpty else {
                return true
            }
            for setting in settings {
                guard let result = setting[kSecTrustSettingsResult as String] as? NSNumber else {
                    return true
                }
                if result.intValue == 1 || result.intValue == 3 {
                    return true
                }
            }
        }
        return false
    }

    public func installAndTrustRootCertificate() throws {
        try ensureRootCA()
        if isRootCertificateTrusted() {
            return
        }

        let keychainPath = try defaultKeychainPath()
        let result = try runCommand(
            "/usr/bin/security",
            arguments: [
                "add-trusted-cert",
                "-r", "trustRoot",
                "-k", keychainPath,
                rootCertificatePEMURL.path
            ],
            workingDirectory: directoryURL
        )
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CertificateFailure.trustInstallFailed(message.isEmpty ? "security 退出码 \(result.status)" : message)
        }
    }

    public func clearLeafCertificates() throws {
        lock.lock()
        defer { lock.unlock() }
        identityCache.removeAll()
        if FileManager.default.fileExists(atPath: leafDirectoryURL.path) {
            try FileManager.default.removeItem(at: leafDirectoryURL)
        }
    }

    private func ensureRootCAUnlocked() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        setPermissions(0o700, for: directoryURL)

        let pemExists = fileManager.fileExists(atPath: rootCertificatePEMURL.path)
        let keyExists = fileManager.fileExists(atPath: rootPrivateKeyURL.path)
        if pemExists && keyExists {
            if !fileManager.fileExists(atPath: rootCertificateDERURL.path) {
                try exportDERUnlocked()
            }
            return
        }

        try? fileManager.removeItem(at: rootCertificatePEMURL)
        try? fileManager.removeItem(at: rootPrivateKeyURL)
        try? fileManager.removeItem(at: rootCertificateDERURL)
        try? fileManager.removeItem(at: leafDirectoryURL)
        identityCache.removeAll()

        try runOpenSSL(
            [
                "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-keyout", rootPrivateKeyURL.path,
                "-out", rootCertificatePEMURL.path,
                "-days", "3650",
                "-subj", "/CN=PacketLens Root CA/O=PacketLens",
                "-addext", "basicConstraints=critical,CA:TRUE",
                "-addext", "keyUsage=critical,keyCertSign,cRLSign",
                "-addext", "subjectKeyIdentifier=hash"
            ],
            workingDirectory: directoryURL
        )
        setPermissions(0o600, for: rootPrivateKeyURL)
        setPermissions(0o644, for: rootCertificatePEMURL)
        try exportDERUnlocked()
    }

    private func exportDERUnlocked() throws {
        try runOpenSSL(
            [
                "x509", "-in", rootCertificatePEMURL.path,
                "-outform", "der",
                "-out", rootCertificateDERURL.path
            ],
            workingDirectory: directoryURL
        )
        setPermissions(0o644, for: rootCertificateDERURL)
    }

    private func importIdentity(from url: URL) throws -> SecIdentity {
        let data = try Data(contentsOf: url)
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: Self.p12Passphrase]
        if #available(macOS 15.0, *) {
            // macOS 默认会把 PKCS#12 私钥写入登录钥匙串，导致每次 TLS 签名都弹出钥匙串授权。
            // 站点证书是运行时动态生成的短期身份，只保留在进程内存中。
            options[kSecImportToMemoryOnly as String] = kCFBooleanTrue
        }
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let array = items as? [[String: Any]],
              let first = array.first,
              let identityValue = first[kSecImportItemIdentity as String] else {
            throw CertificateFailure.identityImportFailed(status)
        }
        return identityValue as! SecIdentity
    }

    private func isUsableLeafCertificate(certURL: URL, keyURL: URL, p12URL: URL) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: certURL.path),
              fileManager.fileExists(atPath: keyURL.path),
              fileManager.fileExists(atPath: p12URL.path) else {
            return false
        }
        let p12Date = (try? p12URL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let caDate = (try? rootCertificatePEMURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return p12Date >= caDate
    }

    private func normalizeHost(_ host: String) throws -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]"), value.count > 2 {
            value = String(value.dropFirst().dropLast())
        }
        while value.hasSuffix("."), value.count > 1 {
            value.removeLast()
        }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: ".-:_")
        guard !value.isEmpty,
              value.utf8.count <= 253,
              value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw CertificateFailure.invalidHost(host)
        }
        return value
    }

    private func sanitizedCommonName(_ host: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: ".-_: ")
        let filtered = host.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        let cleaned = filtered.trimmingCharacters(in: .whitespaces)
        return String((cleaned.isEmpty ? "packetlens.local" : cleaned).prefix(64))
    }

    private func isIPAddress(_ host: String) -> Bool {
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 { return true }
        var ipv6 = in6_addr()
        return inet_pton(AF_INET6, host, &ipv6) == 1
    }

    private func randomSerial() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        var generator = SystemRandomNumberGenerator()
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &generator)
        }
        bytes[0] = 0x01 | (bytes[0] & 0x7F)
        return "0x" + bytes.map { String(format: "%02X", $0) }.joined()
    }

    private func sha256Hex(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func runOpenSSL(_ arguments: [String], workingDirectory: URL) throws {
        let result = try runCommand("/usr/bin/openssl", arguments: arguments, workingDirectory: workingDirectory)
        guard result.status == 0 else {
            throw CertificateFailure.opensslFailed(
                command: arguments.first ?? "openssl",
                status: result.status,
                stderr: result.stderr
            )
        }
    }

    private func defaultKeychainPath() throws -> String {
        let loginPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
        if FileManager.default.fileExists(atPath: loginPath) {
            return loginPath
        }
        let result = try runCommand(
            "/usr/bin/security",
            arguments: ["default-keychain", "-d", "user"],
            workingDirectory: directoryURL
        )
        let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard result.status == 0, !path.isEmpty else {
            throw CertificateFailure.trustInstallFailed("找不到登录钥匙串")
        }
        return path
    }

    private func runCommand(
        _ executable: String,
        arguments: [String],
        workingDirectory: URL
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            process.terminationStatus,
            String(data: stdoutData, encoding: .utf8) ?? "",
            String(data: stderrData, encoding: .utf8) ?? ""
        )
    }

    private func setPermissions(_ permissions: Int, for url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    private static func defaultDirectory() -> URL {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PacketLens", isDirectory: true)
            .appendingPathComponent("Certificates", isDirectory: true)
    }
}
