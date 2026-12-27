import Testing
@testable import PacketLensCore

@Suite("Flow replay and cURL")
struct FlowReplayBuilderTests {
    @Test func curlCommandIncludesURLMethodHeadersPostBodyAndProxy() throws {
        let flow = CaptureFlow(
            sequence: 1,
            kind: .http,
            scheme: "http",
            host: "api.example.com",
            port: 80,
            method: "POST",
            path: "/v1/items?page=1&netType=wifi",
            request: HTTPRequestSnapshot(
                headers: [
                    HTTPHeader(name: "Host", value: "api.example.com"),
                    HTTPHeader(name: "Connection", value: "keep-alive"),
                    HTTPHeader(name: "User-Agent", value: "DemoApp/3.4.0 (macOS; arm64)"),
                    HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded"),
                    HTTPHeader(name: "Content-Length", value: "216"),
                    HTTPHeader(name: "X-Validator", value: "e76o4xOl64TCzR2euCthKJCkP5fUjrrLFA1Sf2BBqMw=")
                ],
                body: HTTPBody(
                    data: Data(
                        "page=1&pagingParams=%7B%22session_id%22%3A%22abc%22%7D&source=catalog".utf8
                    )
                )
            )
        )

        let command = try #require(
            FlowReplayBuilder.curlCommand(for: flow, proxyURL: "http://localhost:9090")
        )
        let expected = #"""
        curl 'http://api.example.com/v1/items?page=1&netType=wifi' \
        -X POST \
        -H 'Host: api.example.com' \
        -H 'Connection: keep-alive' \
        -H 'User-Agent: DemoApp/3.4.0 (macOS; arm64)' \
        -H 'Content-Type: application/x-www-form-urlencoded' \
        -H 'X-Validator: e76o4xOl64TCzR2euCthKJCkP5fUjrrLFA1Sf2BBqMw=' \
        --data-raw 'page=1&pagingParams=%7B%22session_id%22%3A%22abc%22%7D&source=catalog' \
        --proxy http://localhost:9090
        """#

        #expect(command == expected)
        #expect(!command.contains("Content-Length"))
        #expect(!command.contains("--data-binary"))
        #expect(!command.contains("--compressed"))
        #expect(!command.hasSuffix("\\"))

        let lines = command.components(separatedBy: "\n")
        #expect(lines.count == 9)
        for line in lines.dropLast() {
            #expect(line.hasSuffix(" \\"))
        }
        #expect(lines.last == "--proxy http://localhost:9090")
    }

    @Test func curlCommandEscapesSingleQuotesInJSONBody() throws {
        let body = #"{"text":"it's ok"}"#
        let flow = CaptureFlow(
            sequence: 2,
            kind: .https,
            scheme: "https",
            host: "api.example.com",
            port: 443,
            method: "POST",
            path: "/v1/items/reviews",
            request: HTTPRequestSnapshot(
                headers: [HTTPHeader(name: "Content-Type", value: "application/json")],
                body: HTTPBody(data: Data(body.utf8))
            )
        )

        let command = try #require(
            FlowReplayBuilder.curlCommand(for: flow, proxyURL: "http://localhost:9090")
        )
        #expect(command.contains(#"--data-raw '{"text":"it'\''s ok"}'"#))
        #expect(command.hasSuffix("--proxy http://localhost:9090"))
    }

    @Test func curlCommandKeepsGETAndCapturedHeadersWithoutChangingMethod() throws {
        let flow = CaptureFlow(
            sequence: 3,
            kind: .http,
            scheme: "http",
            host: "example.com",
            port: 80,
            method: "GET",
            path: "/v1/items?x=1",
            request: HTTPRequestSnapshot(
                headers: [
                    HTTPHeader(name: "Host", value: "example.com"),
                    HTTPHeader(name: "Accept-Encoding", value: "gzip")
                ]
            )
        )

        let command = try #require(
            FlowReplayBuilder.curlCommand(for: flow, proxyURL: "http://localhost:9090")
        )
        #expect(!command.contains("-X GET"))
        #expect(command.contains("-H 'Host: example.com' \\\n"))
        #expect(command.contains("-H 'Accept-Encoding: gzip' \\\n"))
        #expect(command.hasSuffix("--proxy http://localhost:9090"))
    }

    @Test func curlCommandNotesBinaryAndTruncatedBodies() throws {
        let flow = CaptureFlow(
            sequence: 4,
            kind: .http,
            scheme: "http",
            host: "upload.example.com",
            port: 80,
            method: "PUT",
            path: "/v1/upload",
            request: HTTPRequestSnapshot(
                body: HTTPBody(
                    data: Data([0x00, 0x01, 0x02]),
                    byteCount: 10,
                    isTruncated: true
                )
            )
        )

        let command = try #require(
            FlowReplayBuilder.curlCommand(for: flow, proxyURL: "http://localhost:9090")
        )
        #expect(command.contains("-X PUT \\\n"))
        #expect(!command.contains("--data-raw"))
        #expect(command.contains("# 二进制请求体未包含在命令中"))
        #expect(command.contains("# 请求正文已截断，以上只包含已捕获部分"))
        #expect(command.hasSuffix("--proxy http://localhost:9090\n# 二进制请求体未包含在命令中\n# 请求正文已截断，以上只包含已捕获部分"))
    }

    @Test func curlCommandIncludesCapturedTextWhenTruncatedAndOmitsProxyWhenMissing() throws {
        let flow = CaptureFlow(
            sequence: 5,
            kind: .http,
            scheme: "http",
            host: "api.example.com",
            port: 80,
            method: "POST",
            path: "/v1/submit",
            request: HTTPRequestSnapshot(
                headers: [HTTPHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")],
                body: HTTPBody(
                    data: Data("page=1&source=catalog".utf8),
                    byteCount: 128,
                    isTruncated: true
                )
            )
        )

        let command = try #require(FlowReplayBuilder.curlCommand(for: flow))
        #expect(command.contains("--data-raw 'page=1&source=catalog'"))
        #expect(!command.contains("--proxy"))
        #expect(command.hasSuffix("# 请求正文已截断，以上只包含已捕获部分"))
    }
}
