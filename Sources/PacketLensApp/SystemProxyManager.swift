import Foundation

enum SystemProxyError: Error, LocalizedError {
    case noNetworkServices
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .noNetworkServices:
            return "没有找到可用的网络服务"
        case .commandFailed(let message):
            return "系统代理设置失败：\(message)"
        }
    }
}

enum SystemProxyManager {
    private static let networksetup = "/usr/sbin/networksetup"
    private static let osascript = "/usr/bin/osascript"

    static func enabledServices() throws -> [String] {
        let result = try runProcess(executable: networksetup, arguments: ["-listallnetworkservices"])
        guard result.status == 0 else {
            throw SystemProxyError.commandFailed(result.stderr)
        }
        let services = result.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("*") && !$0.contains("An asterisk") }
        guard !services.isEmpty else { throw SystemProxyError.noNetworkServices }
        return services
    }

    static func isProxyEnabled(host: String, port: UInt16) -> Bool {
        guard let services = try? enabledServices() else { return false }
        for service in services {
            let http = proxyState(service: service, secure: false)
            let https = proxyState(service: service, secure: true)
            if http.enabled, https.enabled,
               http.server == host, https.server == host,
               http.port == Int(port), https.port == Int(port) {
                return true
            }
        }
        return false
    }

    static func setEnabled(_ enabled: Bool, host: String, port: UInt16) throws {
        let services = try enabledServices()
        var commands: [[String]] = []
        for service in services {
            if enabled {
                commands.append(["-setwebproxy", service, host, String(port)])
                commands.append(["-setsecurewebproxy", service, host, String(port)])
                commands.append(["-setwebproxystate", service, "on"])
                commands.append(["-setsecurewebproxystate", service, "on"])
            } else {
                commands.append(["-setwebproxystate", service, "off"])
                commands.append(["-setsecurewebproxystate", service, "off"])
            }
        }

        var failures: [String] = []
        var succeeded = 0
        var permissionDenied = false
        for arguments in commands {
            let result = try runProcess(executable: networksetup, arguments: arguments)
            if result.status == 0 {
                succeeded += 1
            } else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                failures.append(message)
                if isPermissionError(message) {
                    permissionDenied = true
                }
            }
        }

        if succeeded == commands.count {
            return
        }
        if permissionDenied || failures.contains(where: isPermissionError) {
            try runElevated(commands: commands)
            return
        }
        if succeeded == 0 {
            throw SystemProxyError.commandFailed(failures.first ?? "networksetup 执行失败")
        }
    }

    private static func proxyState(service: String, secure: Bool) -> (enabled: Bool, server: String?, port: Int?) {
        let flag = secure ? "-getsecurewebproxy" : "-getwebproxy"
        guard let result = try? runProcess(executable: networksetup, arguments: [flag, service]),
              result.status == 0 else {
            return (false, nil, nil)
        }
        var enabled = false
        var server: String?
        var port: Int?
        for line in result.stdout.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch key {
            case "enabled": enabled = value.lowercased() == "yes"
            case "server": server = value
            case "port": port = Int(value)
            default: break
            }
        }
        return (enabled, server, port)
    }

    private static func runElevated(commands: [[String]]) throws {
        let shellCommand = (["set -e"] + commands.map { command in
            ([networksetup] + command).map(shellQuote).joined(separator: " ")
        }).joined(separator: "; ")
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "do shell script \"\(escaped)\" with administrator privileges"
        let result = try runProcess(executable: osascript, arguments: ["-e", script])
        guard result.status == 0 else {
            throw SystemProxyError.commandFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func runProcess(executable: String, arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
        let stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            process.terminationStatus,
            String(data: stdout, encoding: .utf8) ?? "",
            String(data: stderr, encoding: .utf8) ?? ""
        )
    }

    private static func isPermissionError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("must be root") || lower.contains("authorization") || lower.contains("not permitted") || lower.contains("permission denied")
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
