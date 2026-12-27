import Foundation

public enum ExternalPluginError: Error, LocalizedError {
    case invalidEntrypoint(String)
    case launchFailed(String)
    case timedOut(TimeInterval)
    case nonZeroExit(Int32, String)
    case emptyOutput
    case outputTooLarge(Int)
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEntrypoint(let path):
            return "插件入口无效或不可执行：\(path)"
        case .launchFailed(let message):
            return "插件启动失败：\(message)"
        case .timedOut(let timeout):
            return "插件执行超时（\(Int(timeout)) 秒）"
        case .nonZeroExit(let code, let stderr):
            let suffix = stderr.isEmpty ? "" : "：\(stderr)"
            return "插件退出码 \(code)\(suffix)"
        case .emptyOutput:
            return "插件没有返回任何数据"
        case .outputTooLarge(let limit):
            return "插件输出超过限制（\(limit) 字节）"
        case .invalidJSON(let message):
            return "插件返回的 JSON 无效：\(message)"
        }
    }
}

public enum ExternalProcessRunner {
    public static func run(
        input: Data,
        executableURL: URL,
        workingDirectory: URL,
        pluginID: String,
        timeout: TimeInterval = 5,
        maxOutputBytes: Int = 1_048_576
    ) throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ExternalPluginError.invalidEntrypoint(executableURL.path)
        }

        let process = Process()
        process.executableURL = executableURL
        process.currentDirectoryURL = workingDirectory
        process.arguments = []

        var environment = ProcessInfo.processInfo.environment
        environment["PACKETLENS_PLUGIN_API"] = String(PluginManifest.currentAPIVersion)
        environment["PACKETLENS_PLUGIN_ID"] = pluginID
        process.environment = environment

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let lock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()
        var stdoutOverflow = false
        let group = DispatchGroup()

        group.enter()
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
                return
            }
            lock.lock()
            if stdoutData.count + chunk.count > maxOutputBytes {
                stdoutOverflow = true
            } else {
                stdoutData.append(chunk)
            }
            lock.unlock()
        }

        group.enter()
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
                return
            }
            lock.lock()
            if stderrData.count < 16_384 {
                let remaining = 16_384 - stderrData.count
                stderrData.append(chunk.prefix(remaining))
            }
            lock.unlock()
        }

        group.enter()
        process.terminationHandler = { _ in
            group.leave()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ExternalPluginError.launchFailed(error.localizedDescription)
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try stdinPipe.fileHandleForWriting.write(contentsOf: input)
            } catch {
                // The plugin may exit before consuming all input; exit status carries the real error.
            }
            try? stdinPipe.fileHandleForWriting.close()
        }

        let waitResult = group.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            process.terminate()
            if group.wait(timeout: .now() + 0.5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = group.wait(timeout: .now() + 0.5)
            }
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw ExternalPluginError.timedOut(timeout)
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil

        lock.lock()
        let output = stdoutData
        let errorOutput = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let overflow = stdoutOverflow
        lock.unlock()

        if overflow {
            throw ExternalPluginError.outputTooLarge(maxOutputBytes)
        }
        if process.terminationStatus != 0 {
            throw ExternalPluginError.nonZeroExit(process.terminationStatus, errorOutput)
        }
        guard !output.isEmpty else {
            throw ExternalPluginError.emptyOutput
        }
        return output
    }
}
