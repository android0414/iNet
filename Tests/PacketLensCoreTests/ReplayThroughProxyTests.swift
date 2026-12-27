import Darwin
import Testing
@testable import PacketLensCore

@Suite("Replay through proxy")
struct ReplayThroughProxyTests {
    @Test func composeReplayPreservesHeadersQueryAndBodyThroughLocalProxy() async throws {
        guard let lanAddress = LANAddressResolver.sharedIPv4Addresses().first?.address else {
            return
        }
        let origin = try startOrigins(bindHost: lanAddress)
        defer { Darwin.close(origin.listenFD) }

        var config = ProxyConfiguration()
        config.host = "127.0.0.1"
        config.port = 0
        config.allowLANConnections = false
        config.mitmEnabled = false
        let flowCounter = FlowCounter()
        let engine = ProxyEngine(configuration: config, annotator: PluginManager()) { flow in
            flowCounter.increment()
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let query = "page=1&count=15&netType=wifi&lang=zh-CN&pagingParams=%7B%22session_id%22%3A%22abc%22%7D"
        let url = "http://\(lanAddress):\(origin.port)/v1/items?\(query)"
        let formBody = "page=1&pagingParams=%7B%22session_id%22%3A%22abc%22%7D&uid=10000001"
        let headers: [HTTPHeader] = [
            HTTPHeader(name: "Host", value: "\(lanAddress):\(origin.port)"),
            HTTPHeader(name: "Connection", value: "keep-alive"),
            HTTPHeader(name: "Content-Length", value: "999"),
            HTTPHeader(name: "X-Engine-Type", value: "131.0.6778.103"),
            HTTPHeader(name: "X-Edge-Token", value: "pass-value"),
            HTTPHeader(name: "User-Agent", value: "DemoApp/3.4.0 (macOS; arm64)"),
            HTTPHeader(name: "X-Validator", value: "validator=="),
            HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
            HTTPHeader(name: "Accept-Encoding", value: "gzip, deflate")
        ]
        let request = try FlowReplayBuilder.buildRequest(
            method: "POST",
            urlString: url,
            headers: headers,
            body: Data(formBody.utf8)
        )

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfig.urlCache = nil
        sessionConfig.timeoutIntervalForRequest = 10
        sessionConfig.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: Int(proxyPort),
            "ExcludeSimpleHostnames": false
        ]
        let session = URLSession(configuration: sessionConfig)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(flowCounter.value > 0)
        #expect(String(decoding: data, as: UTF8.self) == "{\"ok\":true}")

        let captured = try #require(origin.captured())
        #expect(captured.head.method == "POST")
        #expect(captured.head.target == "/v1/items?\(query)")
        #expect(captured.head.headers.firstValue(named: "X-Validator") == "validator==")
        #expect(captured.head.headers.firstValue(named: "X-Engine-Type") == "131.0.6778.103")
        #expect(captured.head.headers.firstValue(named: "X-Edge-Token") == "pass-value")
        #expect(captured.head.headers.firstValue(named: "User-Agent") == "DemoApp/3.4.0 (macOS; arm64)")
        #expect(captured.head.headers.firstValue(named: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(String(decoding: captured.body, as: UTF8.self) == formBody)
    }

    private final class FlowCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        func increment() {
            lock.lock()
            count += 1
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }
    }

    private final class CapturedBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (head: ParsedHTTPRequestHead, body: Data)?

        func store(head: ParsedHTTPRequestHead, body: Data) {
            lock.lock()
            value = (head, body)
            lock.unlock()
        }

        func load() -> (head: ParsedHTTPRequestHead, body: Data)? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private struct Origin {
        let listenFD: Int32
        let port: UInt16
        let captured: @Sendable () -> (head: ParsedHTTPRequestHead, body: Data)?
    }

    private func startOrigins(bindHost: String) throws -> Origin {
        let listener = try SocketSupport.makeListenSocket(host: bindHost, port: 0)
        SocketSupport.setNonBlocking(fd: listener.fd, enabled: false)
        let listenFD = listener.fd
        let box = CapturedBox()
        DispatchQueue.global(qos: .userInitiated).async {
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { return }
            SocketSupport.configureTimeouts(fd: client, receive: 5, send: 5)
            defer { Darwin.close(client) }
            do {
                let (headData, initial) = try SocketSupport.readHTTPHead(
                    fd: client,
                    initial: Data(),
                    maxBytes: 64 * 1024
                )
                let head = try HTTPMessageParser.parseRequestHead(headData)
                var body = initial
                if let length = HTTPMessageParser.contentLength(of: head.headers), length > 0 {
                    while body.count < length {
                        guard let chunk = try SocketSupport.receiveChunk(fd: client) else { break }
                        body.append(chunk)
                    }
                }
                box.store(head: head, body: body)
                let responseBody = Data("{\"ok\":true}".utf8)
                let responseHead = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(responseBody.count)\r\nConnection: close\r\n\r\n"
                try SocketSupport.sendAll(fd: client, data: Data(responseHead.utf8) + responseBody)
            } catch {
                // Assertions in the test report the failure.
            }
        }
        return Origin(listenFD: listenFD, port: listener.port, captured: { box.load() })
    }
}
