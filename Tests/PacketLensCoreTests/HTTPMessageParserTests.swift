import Testing
@testable import PacketLensCore

@Suite("HTTPMessageParser")
struct HTTPMessageParserTests {
    @Test func parsesAbsoluteTargetRequest() throws {
        let raw = "GET http://example.com:8080/api/users?q=1 HTTP/1.1\r\nHost: example.com\r\nX-Test: yes\r\n\r\n"
        let head = try HTTPMessageParser.parseRequestHead(Data(raw.utf8))
        #expect(head.method == "GET")
        #expect(head.target == "http://example.com:8080/api/users?q=1")
        #expect(head.version == "HTTP/1.1")
        #expect(head.headers.firstValue(named: "x-test") == "yes")

        let target = try HTTPMessageParser.resolveRequestTarget(head)
        #expect(target.scheme == "http")
        #expect(target.host == "example.com")
        #expect(target.port == 8080)
        #expect(target.originFormPath == "/api/users?q=1")
    }

    @Test func resolvesOriginFormFromHostHeader() throws {
        let raw = "POST /v1/items HTTP/1.1\r\nHost: api.example.com:9000\r\nContent-Length: 3\r\n\r\nabc"
        let head = try HTTPMessageParser.parseRequestHead(Data(raw.utf8))
        let target = try HTTPMessageParser.resolveRequestTarget(head)

        #expect(target.scheme == "http")
        #expect(target.host == "api.example.com")
        #expect(target.port == 9000)
        #expect(target.originFormPath == "/v1/items")
        #expect(HTTPMessageParser.contentLength(of: head.headers) == 3)
    }

    @Test func splitsIPv6ConnectAuthority() throws {
        let (host, port) = try HTTPMessageParser.splitHostAndPort("[2001:db8::1]:8443", defaultPort: 443)
        #expect(host == "2001:db8::1")
        #expect(port == 8443)
    }

    @Test func decodesCompleteChunkedBody() throws {
        let raw = Data("4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n".utf8)
        let decoded = try #require(try HTTPMessageParser.decodeChunkedBody(raw))
        #expect(String(decoding: decoded, as: UTF8.self) == "Wikipedia")
    }

    @Test func incompleteChunkedBodyReturnsNil() throws {
        let raw = Data("4\r\nWi".utf8)
        #expect(try HTTPMessageParser.decodeChunkedBody(raw) == nil)
    }

    @Test func buildsOriginRequestAndStripsProxyHeaders() throws {
        let raw = "POST http://example.com/api?q=1 HTTP/1.1\r\nHost: example.com\r\nProxy-Connection: keep-alive\r\nConnection: keep-alive\r\nContent-Length: 3\r\n\r\nabc"
        let head = try HTTPMessageParser.parseRequestHead(Data(raw.utf8))
        let target = try HTTPMessageParser.resolveRequestTarget(head)
        let body = Data("abc".utf8)
        let forwarded = HTTPMessageParser.buildOriginRequestData(head: head, target: target, rawBody: body)
        let text = String(decoding: forwarded, as: UTF8.self)

        #expect(text.hasPrefix("POST /api?q=1 HTTP/1.1\r\n"))
        #expect(!text.contains("Proxy-Connection"))
        #expect(!text.contains("Connection: keep-alive"))
        #expect(text.contains("Connection: close"))
        #expect(text.hasSuffix("\r\n\r\nabc"))
    }

    @Test func absoluteTargetWithRawCharactersKeepsExistingPercentEscapes() throws {
        // `|` is not a valid URL character; Foundation would otherwise re-encode the
        // already-escaped `%7B` into `%257B` and corrupt every other parameter.
        let rawTarget = "http://api.example.com/v1/items?pagingParams=%7B%22page%22%3A1%7D&tag=a|b&q=%E4%B8%AD%E6%96%87"
        let raw = "GET \(rawTarget) HTTP/1.1\r\nHost: api.example.com\r\n\r\n"
        let head = try HTTPMessageParser.parseRequestHead(Data(raw.utf8))
        let target = try HTTPMessageParser.resolveRequestTarget(head)
        #expect(target.originFormPath.contains("pagingParams=%7B%22page%22%3A1%7D"))
        #expect(target.originFormPath.contains("tag=a%7Cb"))
        #expect(target.originFormPath.contains("q=%E4%B8%AD%E6%96%87"))
        #expect(!target.originFormPath.contains("%257B"))
    }

    @Test func responseBodyHonorsContentLengthAndLimit() {
        let body = HTTPMessageParser.responseBody(
            from: Data("hello world".utf8),
            headers: [HTTPHeader(name: "Content-Length", value: "5")],
            limit: 1_024
        )
        #expect(body.byteCount == 5)
        #expect(body.utf8Text == "hello")
        #expect(!body.isTruncated)

        let truncated = HTTPBody.captured(from: Data(repeating: 65, count: 200), byteCount: 200, limit: 50)
        #expect(truncated.data.count == 50)
        #expect(truncated.byteCount == 200)
        #expect(truncated.isTruncated)
    }
}
