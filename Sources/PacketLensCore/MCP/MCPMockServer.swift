import Darwin
import Foundation

public enum MCPMetadata {
    public static let pluginIdentifier = "com.packetlens.mcp-mock"
    public static let serverName = "PacketLens MCP"
    public static let defaultHost = "127.0.0.1"
    public static let defaultPort: UInt16 = 9_100
    public static let protocolVersion = "2025-03-26"
    public static let mcpPath = "/mcp"

    public static func endpointURL(host: String = defaultHost, port: UInt16 = defaultPort) -> String {
        "http://\(host):\(port)\(mcpPath)"
    }
}

public final class MCPMockServer: @unchecked Sendable {
    public let host: String
    public let requestedPort: UInt16
    public let toolService: MCPMockToolService

    private let acceptQueue = DispatchQueue(label: "com.packetlens.mcp.accept", qos: .userInitiated)
    private let stateLock = NSLock()
    private var source: DispatchSourceRead?
    private var listenFD: Int32 = -1
    private var running = false
    private var actualPort: UInt16 = 0

    public init(
        mockStore: MockRuleStore,
        captureFlowStore: CaptureFlowSnapshotStore = CaptureFlowSnapshotStore(),
        exportDirectory: URL? = nil,
        host: String = MCPMetadata.defaultHost,
        port: UInt16 = MCPMetadata.defaultPort
    ) {
        self.host = host
        self.requestedPort = port
        self.toolService = MCPMockToolService(
            store: mockStore,
            captureFlowStore: captureFlowStore,
            exportDirectory: exportDirectory
        )
    }

    deinit {
        stop()
    }

    public var boundPort: UInt16 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return actualPort
    }

    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    public var endpointURL: String {
        MCPMetadata.endpointURL(host: host, port: boundPort == 0 ? requestedPort : boundPort)
    }

    @discardableResult
    public func start() throws -> UInt16 {
        stateLock.lock()
        if running {
            let port = actualPort
            stateLock.unlock()
            return port
        }
        stateLock.unlock()

        let listener = try SocketSupport.makeListenSocket(host: host, port: requestedPort)

        stateLock.lock()
        listenFD = listener.fd
        actualPort = listener.port
        running = true
        stateLock.unlock()

        let readSource = DispatchSource.makeReadSource(fileDescriptor: listener.fd, queue: acceptQueue)
        readSource.setEventHandler { [weak self] in
            self?.acceptAvailableConnections()
        }
        readSource.setCancelHandler {
            Darwin.close(listener.fd)
        }
        source = readSource
        readSource.resume()
        return listener.port
    }

    public func stop() {
        stateLock.lock()
        guard running else {
            stateLock.unlock()
            return
        }
        running = false
        listenFD = -1
        actualPort = 0
        let currentSource = source
        source = nil
        stateLock.unlock()
        currentSource?.cancel()
    }

    private func acceptAvailableConnections() {
        while true {
            stateLock.lock()
            let active = running
            let fd = listenFD
            stateLock.unlock()
            guard active, fd >= 0 else { return }

            let client = Darwin.accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                return
            }
            SocketSupport.setNoSigPipe(fd: client)
            SocketSupport.setNonBlocking(fd: client, enabled: false)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(fd: client)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        SocketSupport.configureTimeouts(fd: fd, receive: 5, send: 5)

        do {
            let (headData, initialBody) = try SocketSupport.readHTTPHead(
                fd: fd,
                initial: Data(),
                maxBytes: 256 * 1_024
            )
            let requestHead = try HTTPMessageParser.parseRequestHead(headData)
            let body = try readBody(fd: fd, head: requestHead, initial: initialBody)
            let response = makeHTTPResponse(requestHead: requestHead, body: body)
            try SocketSupport.sendAll(fd: fd, data: response)
        } catch {
            let fallback = simpleHTTPResponse(
                statusCode: 400,
                reason: "Bad Request",
                body: Data("{\"error\":\"\(escapeJSON(error.localizedDescription))\"}".utf8),
                contentType: "application/json; charset=utf-8"
            )
            try? SocketSupport.sendAll(fd: fd, data: fallback)
        }
    }

    private func readBody(fd: Int32, head: ParsedHTTPRequestHead, initial: Data) throws -> Data {
        if HTTPMessageParser.usesChunkedTransferEncoding(head.headers) {
            return try SocketSupport.readChunkedBody(fd: fd, initial: initial, maxBytes: 4 * 1_024 * 1_024).decoded
        }
        if let contentLengthText = head.headers.firstValue(named: "Content-Length"),
           let contentLength = Int(contentLengthText) {
            return try SocketSupport.readExact(
                fd: fd,
                initial: initial,
                count: contentLength,
                maxBytes: 4 * 1_024 * 1_024
            )
        }
        return initial
    }

    private func makeHTTPResponse(requestHead: ParsedHTTPRequestHead, body: Data) -> Data {
        let method = requestHead.method.uppercased()
        let path = normalizedPath(from: requestHead.target)

        if requestHead.version == "HTTP/1.1" || requestHead.version == "HTTP/1.0" {
            if method == "OPTIONS" {
                return simpleHTTPResponse(
                    statusCode: 204,
                    reason: "No Content",
                    body: Data(),
                    contentType: nil,
                    extraHeaders: [
                        "Access-Control-Allow-Origin: *",
                        "Access-Control-Allow-Methods: POST, GET, DELETE, OPTIONS",
                        "Access-Control-Allow-Headers: Content-Type, Accept, MCP-Protocol-Version, Mcp-Session-Id"
                    ]
                )
            }

            if method == "GET", path == "/" || path == "/health" {
                let info: [String: Any] = [
                    "name": MCPMetadata.serverName,
                    "version": PacketLensMetadata.version,
                    "transport": "streamable-http",
                    "mcpEndpoint": MCPMetadata.mcpPath
                ]
                let data = (try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])) ?? Data()
                return simpleHTTPResponse(
                    statusCode: 200,
                    reason: "OK",
                    body: data,
                    contentType: "application/json; charset=utf-8"
                )
            }

            if method == "DELETE", path == MCPMetadata.mcpPath {
                return simpleHTTPResponse(statusCode: 204, reason: "No Content", body: Data(), contentType: nil)
            }

            guard path == MCPMetadata.mcpPath || path == MCPMetadata.mcpPath + "/" else {
                return simpleHTTPResponse(
                    statusCode: 404,
                    reason: "Not Found",
                    body: Data("{\"error\":\"not_found\"}".utf8),
                    contentType: "application/json; charset=utf-8"
                )
            }

            guard method == "POST" else {
                return simpleHTTPResponse(
                    statusCode: 405,
                    reason: "Method Not Allowed",
                    body: Data("{\"error\":\"use POST for MCP JSON-RPC\"}".utf8),
                    contentType: "application/json; charset=utf-8",
                    extraHeaders: ["Allow: POST, OPTIONS, DELETE"]
                )
            }
        }

        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: body)
        } catch {
            return jsonRPCErrorResponse(
                id: NSNull(),
                code: -32_700,
                message: "Parse error: invalid JSON"
            )
        }

        if let array = parsed as? [Any] {
            var responses: [[String: Any]] = []
            for item in array {
                if let response = handleJSONRPCMessage(item) {
                    responses.append(response)
                }
            }
            if responses.isEmpty {
                return simpleHTTPResponse(
                    statusCode: 202,
                    reason: "Accepted",
                    body: Data(),
                    contentType: nil,
                    extraHeaders: ["Mcp-Session-Id: \(sessionID)"]
                )
            }
            let data = (try? JSONSerialization.data(withJSONObject: responses, options: [.sortedKeys])) ?? Data("[]".utf8)
            return simpleHTTPResponse(
                statusCode: 200,
                reason: "OK",
                body: data,
                contentType: "application/json; charset=utf-8",
                extraHeaders: ["Mcp-Session-Id: \(sessionID)"]
            )
        }

        guard let response = handleJSONRPCMessage(parsed) else {
            return simpleHTTPResponse(
                statusCode: 202,
                reason: "Accepted",
                body: Data(),
                contentType: nil,
                extraHeaders: ["Mcp-Session-Id: \(sessionID)"]
            )
        }
        let data = (try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])) ?? Data("{}".utf8)
        return simpleHTTPResponse(
            statusCode: 200,
            reason: "OK",
            body: data,
            contentType: "application/json; charset=utf-8",
            extraHeaders: ["Mcp-Session-Id: \(sessionID)"]
        )
    }

    private let sessionID = UUID().uuidString

    private func handleJSONRPCMessage(_ raw: Any) -> [String: Any]? {
        guard let message = raw as? [String: Any] else {
            return jsonRPCError(id: NSNull(), code: -32_600, message: "Invalid Request")
        }
        let hasID = message.keys.contains("id")
        let requestID: Any = message["id"] ?? NSNull()
        guard let method = message["method"] as? String else {
            return hasID ? jsonRPCError(id: requestID, code: -32_600, message: "Invalid Request") : nil
        }
        let params = message["params"] as? [String: Any] ?? [:]

        if !hasID {
            return nil
        }

        switch method {
        case "initialize":
            let requestedVersion = params["protocolVersion"] as? String
            let result: [String: Any] = [
                "protocolVersion": requestedVersion?.isEmpty == false ? requestedVersion! : MCPMetadata.protocolVersion,
                "capabilities": [
                    "tools": ["listChanged": false],
                    "resources": ["subscribe": false, "listChanged": false]
                ],
                "serverInfo": [
                    "name": MCPMetadata.serverName,
                    "version": PacketLensMetadata.version
                ],
                "instructions": "PacketLens MCP. Use capture_search and capture_stats to inspect captured traffic, capture_get to read complete request/response data, and capture_export to write request.txt and response.txt into sequence_date folders grouped by API path for batches. Exported files are available through resources/list and resources/read. Use mock_* tools to manage response cases, parameter routes and composite scenarios."
            ]
            return ["jsonrpc": "2.0", "id": requestID, "result": result]

        case "ping":
            return ["jsonrpc": "2.0", "id": requestID, "result": [:]]

        case "tools/list":
            let tools: [[String: Any]] = toolService.tools().map { tool in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "inputSchema": tool.inputSchema
                ]
            }
            return ["jsonrpc": "2.0", "id": requestID, "result": ["tools": tools]]

        case "tools/call":
            guard let name = params["name"] as? String, !name.isEmpty else {
                return jsonRPCError(id: requestID, code: -32_602, message: "Missing tool name")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let callResult = toolService.call(name: name, arguments: arguments)
            var content: [[String: Any]] = [
                ["type": "text", "text": callResult.text]
            ]
            for resource in callResult.embeddedResources {
                var payload: [String: Any] = [
                    "uri": resource.uri,
                    "mimeType": resource.mimeType
                ]
                if let text = resource.text {
                    payload["text"] = text
                } else if let blob = resource.blobBase64 {
                    payload["blob"] = blob
                }
                content.append([
                    "type": "resource",
                    "resource": payload
                ])
            }
            let result: [String: Any] = [
                "content": content,
                "isError": callResult.isError
            ]
            return ["jsonrpc": "2.0", "id": requestID, "result": result]

        case "resources/list":
            return [
                "jsonrpc": "2.0",
                "id": requestID,
                "result": [
                    "resources": toolService.resourceList()
                ]
            ]

        case "resources/read":
            guard let uri = params["uri"] as? String, !uri.isEmpty else {
                return jsonRPCError(id: requestID, code: -32_602, message: "Missing resource uri")
            }
            do {
                let contents = try toolService.readResource(uri: uri)
                return [
                    "jsonrpc": "2.0",
                    "id": requestID,
                    "result": [
                        "contents": contents
                    ]
                ]
            } catch {
                return jsonRPCError(id: requestID, code: -32_002, message: error.localizedDescription)
            }

        default:
            return jsonRPCError(id: requestID, code: -32_601, message: "Method not found: \(method)")
        }
    }

    private func jsonRPCErrorResponse(
        id: Any,
        code: Int,
        message: String
    ) -> Data {
        let payload = jsonRPCError(id: id, code: code, message: message)
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
        return simpleHTTPResponse(
            statusCode: 200,
            reason: "OK",
            body: data,
            contentType: "application/json; charset=utf-8"
        )
    }

    private func jsonRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
    }

    private func normalizedPath(from target: String) -> String {
        let pathPart: String
        if let components = URLComponents(string: target), components.scheme != nil {
            pathPart = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        } else {
            pathPart = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "/"
        }
        return pathPart.isEmpty ? "/" : pathPart
    }

    private func simpleHTTPResponse(
        statusCode: Int,
        reason: String,
        body: Data,
        contentType: String?,
        extraHeaders: [String] = []
    ) -> Data {
        var lines = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Connection: close",
            "Cache-Control: no-store",
            "Access-Control-Allow-Origin: *"
        ]
        if let contentType {
            lines.append("Content-Type: \(contentType)")
        }
        if statusCode != 204 {
            lines.append("Content-Length: \(body.count)")
        }
        lines.append(contentsOf: extraHeaders)
        let head = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        return statusCode == 204 ? head : head + body
    }

    private func escapeJSON(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
}
