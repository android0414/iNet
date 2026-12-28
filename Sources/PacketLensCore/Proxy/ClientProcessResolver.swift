import Foundation

public struct ClientProcessInfo: Equatable, Sendable {
    public let pid: Int32?
    public let name: String?

    public init(pid: Int32? = nil, name: String? = nil) {
        self.pid = pid
        self.name = name
    }

    public static let unknown = ClientProcessInfo()
}

public enum ClientProcessResolver {
    /// 进程识别缓存：每条新连接都 fork/exec `lsof` 代价很高，
    /// 同一客户端端口在短时间内复用同一结果（流式下载等长连接场景重复解析最常见）。
    private final class CacheBox: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [UInt16: (info: ClientProcessInfo, date: Date)] = [:]

        func get(_ port: UInt16) -> ClientProcessInfo? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = entries[port], Date().timeIntervalSince(entry.date) < 15 else { return nil }
            return entry.info
        }

        func set(_ port: UInt16, _ info: ClientProcessInfo) {
            lock.lock()
            defer { lock.unlock() }
            entries[port] = (info, Date())
            if entries.count > 256 {
                // 丢弃超过 60 秒的旧条目，控制内存。
                let cutoff = Date().addingTimeInterval(-60)
                entries = entries.filter { $0.value.date > cutoff }
                if entries.count > 256 { entries.removeAll(keepingCapacity: true) }
            }
        }
    }

    private static let cache = CacheBox()

    public static func resolve(clientFD: Int32) -> ClientProcessInfo {
        guard let port = SocketSupport.peerPort(fd: clientFD) else {
            return .unknown
        }
        return resolve(port: port)
    }

    public static func resolve(port: UInt16) -> ClientProcessInfo {
        if let cached = cache.get(port) { return cached }
        let info = resolveUncached(port: port)
        cache.set(port, info)
        return info
    }

    private static func resolveUncached(port: UInt16) -> ClientProcessInfo {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["+c", "0", "-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED", "-Fpcn"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .unknown
        }

        let group = DispatchGroup()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        if group.wait(timeout: .now() + 0.5) == .timedOut {
            process.terminate()
            _ = group.wait(timeout: .now() + 0.2)
            return .unknown
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard let stdout = String(data: data, encoding: .utf8) else {
            return .unknown
        }

        struct Block {
            var pid: Int32?
            var name: String?
            var endpoints: [String]
        }

        var blocks: [Block] = []
        for rawLine in stdout.split(separator: "\n") {
            let line = String(rawLine)
            guard let marker = line.first else { continue }
            let value = String(line.dropFirst())
            switch marker {
            case "p":
                blocks.append(Block(pid: Int32(value), name: nil, endpoints: []))
            case "c":
                if blocks.isEmpty {
                    blocks.append(Block(pid: nil, name: value, endpoints: []))
                } else {
                    blocks[blocks.count - 1].name = value
                }
            case "n":
                if !blocks.isEmpty {
                    blocks[blocks.count - 1].endpoints.append(value)
                }
            default:
                continue
            }
        }

        let localEndpointMarker = ":\(port)->"
        let matched = blocks.first { block in
            block.name != "PacketLens" && block.endpoints.contains { $0.contains(localEndpointMarker) }
        } ?? blocks.first { $0.name != "PacketLens" } ?? blocks.first

        guard let matched else { return .unknown }
        return ClientProcessInfo(pid: matched.pid, name: matched.name)
    }
}
