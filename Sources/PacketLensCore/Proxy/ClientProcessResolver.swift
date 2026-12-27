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
    public static func resolve(clientFD: Int32) -> ClientProcessInfo {
        guard let port = SocketSupport.peerPort(fd: clientFD) else {
            return .unknown
        }
        return resolve(port: port)
    }

    public static func resolve(port: UInt16) -> ClientProcessInfo {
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
