import Security
import Testing
@testable import PacketLensCore

@Suite("Certificate portal")
struct CertificatePortalTests {
    @Test func portalMatchesHostAndLocalIPOnlyOnProxyPort() {
        let local = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 9090, originFormPath: "/ssl")
        #expect(CertificatePortal.matches(target: local))
        #expect(CertificatePortal.matches(target: local, configurationPort: 9090))

        let localIP = ResolvedRequestTarget(scheme: "http", host: "127.0.0.1", port: 9090, originFormPath: "/ssl")
        #expect(CertificatePortal.matches(target: localIP, configurationPort: 9090))
        #expect(!CertificatePortal.matches(target: localIP, configurationPort: 9091))

        let external = ResolvedRequestTarget(scheme: "http", host: "example.com", port: 80, originFormPath: "/ssl")
        #expect(!CertificatePortal.matches(target: external, configurationPort: 9090))
    }

    @Test func portalServesInstallPageAndMobileProfiles() throws {
        let certificate = Data([0x30, 0x82, 0x00, 0x01])
        let head = ParsedHTTPRequestHead(method: "GET", target: "/ssl", version: "HTTP/1.1", headers: [])

        let rootTarget = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/")
        let redirect = try #require(CertificatePortal.response(
            requestHead: head,
            target: rootTarget,
            userAgent: nil,
            certificateDER: certificate
        ))
        #expect(redirect.statusCode == 302)
        #expect(redirect.headers.firstValue(named: "Location") == "http://packetlens.local/ssl")

        let portalTarget = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/ssl")
        let html = try #require(CertificatePortal.response(
            requestHead: head,
            target: portalTarget,
            userAgent: "Mozilla/5.0 (Macintosh)",
            certificateDER: certificate
        ))
        #expect(html.statusCode == 200)
        #expect(html.headers.firstValue(named: "Content-Type")?.contains("text/html") == true)
        #expect(String(decoding: html.body, as: UTF8.self).contains("/ssl/ios"))
        #expect(String(decoding: html.body, as: UTF8.self).contains("/ssl/android"))

        let iosTarget = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/ssl")
        let ios = try #require(CertificatePortal.response(
            requestHead: head,
            target: iosTarget,
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)",
            certificateDER: certificate
        ))
        #expect(ios.statusCode == 200)
        #expect(ios.headers.firstValue(named: "Content-Type") == "application/x-apple-aspen-config")
        let plist = try #require(PropertyListSerialization.propertyList(from: ios.body, options: [], format: nil) as? [String: Any])
        let payloads = try #require(plist["PayloadContent"] as? [[String: Any]])
        let certPayload = try #require(payloads.first)
        #expect(certPayload["PayloadType"] as? String == "com.apple.security.root")
        #expect(certPayload["PayloadContent"] as? Data == certificate)

        let androidTarget = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/ssl/android")
        let android = try #require(CertificatePortal.response(
            requestHead: head,
            target: androidTarget,
            userAgent: nil,
            certificateDER: certificate
        ))
        #expect(android.headers.firstValue(named: "Content-Type") == "application/x-x509-ca-cert")
        #expect(android.body == certificate)

        let missing = try #require(CertificatePortal.response(
            requestHead: head,
            target: portalTarget,
            userAgent: nil,
            certificateDER: nil
        ))
        #expect(missing.statusCode == 503)
    }

    @Test func portalRejectsWritesAndUnknownPaths() throws {
        let certificate = Data([0x30, 0x82, 0x00, 0x01])
        let target = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/ssl/pem")
        let post = ParsedHTTPRequestHead(method: "POST", target: "/ssl/pem", version: "HTTP/1.1", headers: [])
        let methodResponse = try #require(CertificatePortal.response(
            requestHead: post,
            target: target,
            userAgent: nil,
            certificateDER: certificate
        ))
        #expect(methodResponse.statusCode == 405)

        let unknown = ResolvedRequestTarget(scheme: "http", host: "packetlens.local", port: 80, originFormPath: "/ssl/unknown")
        let get = ParsedHTTPRequestHead(method: "GET", target: "/ssl/unknown", version: "HTTP/1.1", headers: [])
        let notFound = try #require(CertificatePortal.response(
            requestHead: get,
            target: unknown,
            userAgent: nil,
            certificateDER: certificate
        ))
        #expect(notFound.statusCode == 404)
    }
}
