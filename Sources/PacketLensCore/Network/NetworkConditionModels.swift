import Foundation

public struct NetworkConditionProfile: Codable, Equatable, Hashable, Sendable {
    public var downloadKbps: Int
    public var uploadKbps: Int
    public var downloadLatencyMs: Int
    public var uploadLatencyMs: Int
    public var downloadPacketLossPercent: Double
    public var uploadPacketLossPercent: Double
    public var randomizeBandwidth: Bool

    public init(
        downloadKbps: Int,
        uploadKbps: Int,
        downloadLatencyMs: Int,
        uploadLatencyMs: Int,
        downloadPacketLossPercent: Double = 0,
        uploadPacketLossPercent: Double = 0,
        randomizeBandwidth: Bool = true
    ) {
        self.downloadKbps = max(0, downloadKbps)
        self.uploadKbps = max(0, uploadKbps)
        self.downloadLatencyMs = max(0, downloadLatencyMs)
        self.uploadLatencyMs = max(0, uploadLatencyMs)
        self.downloadPacketLossPercent = min(100, max(0, downloadPacketLossPercent))
        self.uploadPacketLossPercent = min(100, max(0, uploadPacketLossPercent))
        self.randomizeBandwidth = randomizeBandwidth
    }

    public var downloadBytesPerSecond: Double {
        Double(downloadKbps) * 1_000 / 8
    }

    public var uploadBytesPerSecond: Double {
        Double(uploadKbps) * 1_000 / 8
    }
}

public enum NetworkConditionPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case loss100
    case veryBad
    case slow
    case medium
    case edge2G
    case threeG
    case lte4G
    case wifi
    case wifi80211ac
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .loss100: "100% 丢包"
        case .veryBad: "非常糟糕的网络"
        case .slow: "慢速网络"
        case .medium: "中型网络"
        case .edge2G: "2G (EDGE)"
        case .threeG: "3G"
        case .lte4G: "4G (LTE)"
        case .wifi: "Wi-Fi"
        case .wifi80211ac: "Wi-Fi 802.11ac"
        case .custom: "自定义"
        }
    }

    public var profile: NetworkConditionProfile {
        switch self {
        case .loss100:
            NetworkConditionProfile(
                downloadKbps: 128,
                uploadKbps: 128,
                downloadLatencyMs: 0,
                uploadLatencyMs: 0,
                downloadPacketLossPercent: 100,
                uploadPacketLossPercent: 100,
                randomizeBandwidth: false
            )
        case .veryBad:
            NetworkConditionProfile(
                downloadKbps: 120,
                uploadKbps: 60,
                downloadLatencyMs: 1_200,
                uploadLatencyMs: 1_200,
                downloadPacketLossPercent: 10,
                uploadPacketLossPercent: 10
            )
        case .slow:
            NetworkConditionProfile(
                downloadKbps: 400,
                uploadKbps: 200,
                downloadLatencyMs: 600,
                uploadLatencyMs: 600,
                downloadPacketLossPercent: 2,
                uploadPacketLossPercent: 2
            )
        case .medium:
            NetworkConditionProfile(
                downloadKbps: 1_500,
                uploadKbps: 750,
                downloadLatencyMs: 150,
                uploadLatencyMs: 150,
                downloadPacketLossPercent: 0.5,
                uploadPacketLossPercent: 0.5
            )
        case .edge2G:
            NetworkConditionProfile(
                downloadKbps: 240,
                uploadKbps: 120,
                downloadLatencyMs: 800,
                uploadLatencyMs: 800
            )
        case .threeG:
            NetworkConditionProfile(
                downloadKbps: 780,
                uploadKbps: 330,
                downloadLatencyMs: 400,
                uploadLatencyMs: 400
            )
        case .lte4G:
            NetworkConditionProfile(
                downloadKbps: 4_000,
                uploadKbps: 1_500,
                downloadLatencyMs: 70,
                uploadLatencyMs: 70
            )
        case .wifi:
            NetworkConditionProfile(
                downloadKbps: 10_000,
                uploadKbps: 5_000,
                downloadLatencyMs: 20,
                uploadLatencyMs: 20
            )
        case .wifi80211ac:
            NetworkConditionProfile(
                downloadKbps: 50_000,
                uploadKbps: 25_000,
                downloadLatencyMs: 5,
                uploadLatencyMs: 5
            )
        case .custom:
            NetworkConditionPreset.threeG.profile
        }
    }

    public static var editorPresets: [NetworkConditionPreset] {
        [.loss100, .veryBad, .slow, .medium, .edge2G, .threeG, .lte4G, .wifi, .wifi80211ac, .custom]
    }
}

public struct NetworkConditionRule: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var isEnabled: Bool
    public var host: String
    public var applyGlobally: Bool
    public var preset: NetworkConditionPreset
    public var profile: NetworkConditionProfile

    public init(
        id: UUID = UUID(),
        name: String = "",
        isEnabled: Bool = false,
        host: String = "",
        applyGlobally: Bool = false,
        preset: NetworkConditionPreset = .threeG,
        profile: NetworkConditionProfile? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.host = host
        self.applyGlobally = applyGlobally
        self.preset = preset
        self.profile = profile ?? preset.profile
    }

    public static func newRule() -> NetworkConditionRule {
        NetworkConditionRule(isEnabled: true, preset: .threeG)
    }

    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "无题" : trimmed
    }

    public var hostSummary: String {
        if applyGlobally { return "所有主机" }
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未指定" : trimmed
    }

    public var profileSummary: String {
        "\(preset.title) (下载 < \(profile.downloadKbps) kbps · 上传 < \(profile.uploadKbps) kbps · \(profile.downloadLatencyMs) ms)"
    }
}

public struct NetworkConditionsConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var activeRuleID: UUID?
    public var rules: [NetworkConditionRule]

    public init(
        isEnabled: Bool = false,
        activeRuleID: UUID? = nil,
        rules: [NetworkConditionRule] = []
    ) {
        self.isEnabled = isEnabled
        self.activeRuleID = activeRuleID
        self.rules = rules
    }

    public static let empty = NetworkConditionsConfiguration()
}
