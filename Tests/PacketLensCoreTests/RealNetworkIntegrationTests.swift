import Testing
@testable import PacketLensCore

@Suite("Real network integration")
struct RealNetworkIntegrationTests {
    @Test func curlHTTPSThroughMITMAgainstPublicSite() async throws {
        guard ProcessInfo.processInfo.environment["PACKETLENS_NETWORK_TESTS"] == "1" else {
            return
        }

        let certDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PacketLensNetworkTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: certDirectory) }

        let authority = CertificateAuthority(directoryURL: certDirectory)
        try authority.ensureRootCA()

        let (flowStream, continuation) = AsyncStream<CaptureFlow>.makeStream()
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            continuation.finish()
        }
        defer {
            timeoutTask.cancel()
            continuation.finish()
        }

        let engine = ProxyEngine(
            configuration: ProxyConfiguration(
                host: "127.0.0.1",
                port: 0,
                connectTimeout: 8,
                upstreamTimeout: 12,
                tunnelIdleTimeout: 10,
                captureBodyLimit: 256 * 1024,
                maxHeaderBytes: 64 * 1024,
                maxRequestBodyBytes: 1_048_576,
                maxFlows: 100,
                mitmEnabled: true,
                mitmBypassHosts: [],
                keepAliveTimeout: 10
            ),
            certificateAuthority: authority,
            annotator: PluginManager()
        ) { flow in
            continuation.yield(flow)
        }
        let proxyPort = try engine.start()
        defer { engine.stop() }

        let result = try runCurl(
            proxyPort: proxyPort,
            caPEMPath: authority.rootCertificatePEMURL.path,
            url: "https://example.com/"
        )
        #expect(result.status == 0, "curl failed: \(result.stderr)")
        #expect(result.stdout.contains("Example Domain"))

        var finalFlow: CaptureFlow?
        var iterator = flowStream.makeAsyncIterator()
        while let flow = await iterator.next() {
            if flow.state.isTerminal, flow.host == "example.com" {
                finalFlow = flow
                break
            }
        }
        let flow = try #require(finalFlow)
        #expect(flow.kind == .https)
        #expect(flow.statusCode == 200)
        #expect(flow.scheme == "https")
        #expect(flow.response?.body.utf8Text?.contains("Example Domain") == true)
        #expect(flow.errorMessage == nil)
    }

    private func runCurl(
        proxyPort: UInt16,
        caPEMPath: String,
        url: String
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = [
            "--silent", "--show-error", "--max-time", "18",
            "--cacert", caPEMPath,
            "--proxy", "http://127.0.0.1:\(proxyPort)",
            url
        ]
        var environment = ProcessInfo.processInfo.environment
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy", "NO_PROXY", "no_proxy"] {
            environment.removeValue(forKey: key)
        }
        process.environment = environment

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
}
