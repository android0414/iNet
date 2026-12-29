import Testing
@testable import PacketLensCore

@Suite("Proxy configuration")
struct ProxyConfigurationTests {
    @Test func listenHostHonorsLANModeAndLocalHostNormalizesWildcard() {
        let defaultConfiguration = ProxyConfiguration()
        #expect(defaultConfiguration.allowLANConnections)
        #expect(defaultConfiguration.listenHost == "0.0.0.0")
        #expect(defaultConfiguration.localProxyHost == "127.0.0.1")

        let localOnly = ProxyConfiguration(allowLANConnections: false)
        #expect(localOnly.listenHost == "127.0.0.1")
        #expect(localOnly.localProxyHost == "127.0.0.1")

        let lanEnabled = ProxyConfiguration(allowLANConnections: true)
        #expect(lanEnabled.listenHost == "0.0.0.0")
        #expect(lanEnabled.localProxyHost == "127.0.0.1")

        let explicitLAN = ProxyConfiguration(host: "192.0.2.10", allowLANConnections: false)
        #expect(explicitLAN.listenHost == "192.0.2.10")
        #expect(explicitLAN.localProxyHost == "192.0.2.10")

        let wildcard = ProxyConfiguration(host: "0.0.0.0")
        #expect(wildcard.listenHost == "0.0.0.0")
        #expect(wildcard.localProxyHost == "127.0.0.1")

        let localhost = ProxyConfiguration(host: "localhost", allowLANConnections: false)
        #expect(localhost.listenHost == "127.0.0.1")
        #expect(localhost.localProxyHost == "127.0.0.1")
    }

    @Test func configurationRoundTripAndBackwardCompatibleDecode() throws {
        let configuration = ProxyConfiguration(port: 9091, allowLANConnections: true)
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(ProxyConfiguration.self, from: data)
        #expect(decoded == configuration)

        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "allowLANConnections")
        legacyObject.removeValue(forKey: "upstreamRetryCount")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let legacy = try JSONDecoder().decode(ProxyConfiguration.self, from: legacyData)
        #expect(legacy.port == 9091)
        #expect(legacy.allowLANConnections)
        #expect(legacy.listenHost == "0.0.0.0")
        // 旧配置缺少重试字段时默认不重试，保持上游失败原样上报。
        #expect(legacy.upstreamRetryCount == 0)
        #expect(ProxyConfiguration().upstreamRetryCount == 0)

        let withRetries = ProxyConfiguration(port: 9092, upstreamRetryCount: 3)
        #expect(withRetries.upstreamRetryCount == 3)
        let retryData = try JSONEncoder().encode(withRetries)
        let retryDecoded = try JSONDecoder().decode(ProxyConfiguration.self, from: retryData)
        #expect(retryDecoded.upstreamRetryCount == 3)
        #expect(ProxyConfiguration(upstreamRetryCount: -5).upstreamRetryCount == 0)
    }

    @Test func lanAddressResolverExcludesLoopbackAndDuplicates() {
        let addresses = LANAddressResolver.sharedIPv4Addresses()
        #expect(Set(addresses.map(\.address)).count == addresses.count)
        for address in addresses {
            #expect(!address.address.hasPrefix("127."))
            #expect(!address.address.hasPrefix("169.254."))
            #expect(address.address.contains("."))
        }
    }
}
