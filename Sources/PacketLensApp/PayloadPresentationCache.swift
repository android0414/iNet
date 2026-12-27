import Foundation
import PacketLensCore

struct PayloadPresentation: Sendable {
    let decodedBody: HTTPBody
    let formattedText: String
    let structuredValue: StructuredPayloadValue?
    let isJSON: Bool
}

final class PayloadPresentationCache: @unchecked Sendable {
    static let shared = PayloadPresentationCache()

    private let lock = NSLock()
    private let maxEntries = 12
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
                let formatted = HTTPDisplayFormatter.bodyDisplayText(body: decoded, contentType: type)
                let structured = StructuredPayloadParser.parse(body: decoded, contentType: type)
                let isJSON = JSONCodeFormatter.prettyPrintedIfValid(formatted) != nil
                return PayloadPresentation(
                    decodedBody: decoded,
                    formattedText: formatted,
                    structuredValue: structured,
                    isJSON: isJSON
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
