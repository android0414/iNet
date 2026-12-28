import Foundation
import PacketLensCore

struct PayloadPresentation: Sendable {
    let decodedBody: HTTPBody
    let formattedText: String
    let structuredValue: StructuredPayloadValue?
    let isJSON: Bool
    /// 媒体/二进制正文：只展示十六进制摘要，不尝试 JSON / TreeView 解析。
    let isBinary: Bool
    let mediaKind: String?
}

final class PayloadPresentationCache: @unchecked Sendable {
    static let shared = PayloadPresentationCache()

    private let lock = NSLock()
    private let maxEntries = 24
    private var cache: [String: PayloadPresentation] = [:]
    private var order: [String] = []
    private var inFlight: [String: Task<PayloadPresentation, Never>] = [:]

    static func key(
        flowID: UUID,
        side: String,
        rawBody: HTTPBody,
        contentType: String?,
        contentEncoding: String?
    ) -> String {
        [
            flowID.uuidString,
            side,
            String(rawBody.byteCount),
            String(rawBody.data.count),
            rawBody.isTruncated ? "1" : "0",
            contentType ?? "",
            contentEncoding ?? ""
        ].joined(separator: "|")
    }

    func cached(for key: String) -> PayloadPresentation? {
        lock.lock()
        defer { lock.unlock() }
        guard let presentation = cache[key] else { return nil }
        touchLocked(key)
        return presentation
    }

    func presentation(
        key: String,
        rawBody: HTTPBody,
        contentEncoding: String?,
        contentType: String?
    ) async -> PayloadPresentation {
        if let cached = cached(for: key) {
            return cached
        }
        let task: Task<PayloadPresentation, Never> = {
            lock.lock()
            if let existing = inFlight[key] {
                lock.unlock()
                return existing
            }
            let raw = rawBody
            let encoding = contentEncoding
            let type = contentType
            let newTask = Task.detached(priority: .userInitiated) {
                let decoded = HTTPContentDecoder.decodedBody(raw, contentEncoding: encoding)
                let mediaKind = HTTPBodyClassifier.mediaKind(contentType: type)
                let isBinary = HTTPBodyClassifier.looksBinary(body: decoded, contentType: type)
                let formatted: String
                let structured: StructuredPayloadValue?
                let isJSON: Bool
                if isBinary {
                    formatted = HTTPDisplayFormatter.hexDump(decoded.data, limit: 4_096)
                    structured = nil
                    isJSON = false
                } else {
                    formatted = HTTPDisplayFormatter.bodyDisplayText(body: decoded, contentType: type)
                    structured = StructuredPayloadParser.parse(body: decoded, contentType: type)
                    isJSON = formatted.hasPrefix("{") || formatted.hasPrefix("[")
                        ? (JSONCodeFormatter.prettyPrintedIfValid(formatted) != nil)
                        : false
                }
                return PayloadPresentation(
                    decodedBody: decoded,
                    formattedText: formatted,
                    structuredValue: structured,
                    isJSON: isJSON,
                    isBinary: isBinary,
                    mediaKind: mediaKind
                )
            }
            inFlight[key] = newTask
            lock.unlock()
            return newTask
        }()
        let result = await task.value
        lock.lock()
        inFlight[key] = nil
        storeLocked(result, forKey: key)
        lock.unlock()
        return result
    }

    func clear() {
        lock.lock()
        cache.removeAll()
        order.removeAll()
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        lock.unlock()
    }

    private func storeLocked(_ presentation: PayloadPresentation, forKey key: String) {
        cache[key] = presentation
        touchLocked(key)
        while cache.count > maxEntries, let oldest = order.first {
            order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private func touchLocked(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
