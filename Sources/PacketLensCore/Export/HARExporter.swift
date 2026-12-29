import Foundation

public enum HARExportError: Error, LocalizedError {
    case serializationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .serializationFailed(let message):
            return "HAR 导出失败：\(message)"
        }
    }
}

public enum HARExporter {
    public static func data(from flows: [CaptureFlow]) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let ordered = flows.sorted { $0.sequence < $1.sequence }
        let entries: [[String: Any]] = ordered.map { flow in
            var entry: [String: Any] = [
                "startedDateTime": formatter.string(from: flow.startedAt),
                "time": max(0, flow.durationMs),
                "request": requestObject(for: flow),
                "response": responseObject(for: flow),
                "cache": [:],
                "timings": [
                    "send": 0,
                    "wait": max(0, flow.durationMs),
                    "receive": 0
                ],
                "_packetLens": [
                    "kind": flow.kind.rawValue,
                    "sequence": flow.sequence,
                    "mappedRuleName": flow.mappedRuleName ?? NSNull(),
                    "mappingKind": flow.mappingKind?.rawValue ?? NSNull(),
                    "clientApp": flow.clientAppName ?? NSNull(),
                    "remoteAddress": flow.remoteAddress ?? NSNull(),
                    "note": flow.note ?? NSNull(),
                    "isFavorite": flow.isFavorite,
                    "annotations": flow.annotations.map { annotation in
                        [
                            "plugin": annotation.pluginName,
                            "title": annotation.title,
                            "detail": annotation.detail,
                            "severity": annotation.severity.rawValue
                        ]
                    }
                ]
            ]

            if let statusCode = flow.statusCode {
                entry["response"] = responseObject(for: flow, overrideStatus: statusCode)
            }
            if let errorMessage = flow.errorMessage {
                entry["_error"] = errorMessage
            }
            return entry
        }

        let har: [String: Any] = [
            "log": [
                "version": "1.2",
                "creator": [
                    "name": "PacketLens",
                    "version": PacketLensMetadata.version
                ],
                "pages": [],
                "entries": entries
            ]
        ]

        do {
            return try JSONSerialization.data(withJSONObject: har, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw HARExportError.serializationFailed(error.localizedDescription)
        }
    }

    private static func requestObject(for flow: CaptureFlow) -> [String: Any] {
        var request: [String: Any] = [
            "method": flow.method,
            "url": flow.url,
            "httpVersion": flow.request.protocolVersion,
            "cookies": [],
            "headers": flow.request.headers.map { ["name": $0.name, "value": $0.value] },
            "queryString": queryItems(for: flow.url),
            "headersSize": -1,
            "bodySize": flow.request.body.byteCount
        ]

        if !flow.request.body.isEmpty {
            request["postData"] = bodyObject(
                body: flow.request.body,
                mimeType: flow.request.headers.firstValue(named: "Content-Type") ?? "application/octet-stream"
            )
        }
        return request
    }

    private static func responseObject(for flow: CaptureFlow, overrideStatus: Int? = nil) -> [String: Any] {
        let headers = flow.response?.headers ?? []
        let body = flow.response?.body ?? HTTPBody(data: Data())
        let mimeType = headers.firstValue(named: "Content-Type") ?? ""

        var content: [String: Any] = [
            "size": body.byteCount,
            "mimeType": mimeType
        ]
        if let text = body.utf8Text {
            content["text"] = text
        } else if !body.data.isEmpty {
            content["text"] = body.base64
            content["encoding"] = "base64"
        }

        return [
            "status": overrideStatus ?? flow.statusCode ?? 0,
            "statusText": flow.errorMessage ?? "",
            "httpVersion": flow.response?.protocolVersion ?? flow.protocolVersion ?? "HTTP/1.1",
            "cookies": [],
            "headers": headers.map { ["name": $0.name, "value": $0.value] },
            "content": content,
            "redirectURL": headers.firstValue(named: "Location") ?? "",
            "headersSize": -1,
            "bodySize": body.byteCount
        ]
    }

    private static func bodyObject(body: HTTPBody, mimeType: String) -> [String: Any] {
        var object: [String: Any] = [
            "mimeType": mimeType,
            "text": body.utf8Text ?? body.base64
        ]
        if body.utf8Text == nil {
            object["encoding"] = "base64"
        }
        return object
    }

    private static func queryItems(for url: String) -> [[String: String]] {
        // Use the shared parser so a URL with raw `|`/spaces/non-ASCII does not get its
        // already-escaped parameters double-encoded in the exported HAR.
        ComposeRequestCodec.queryPairs(from: url).map { pair in
            [
                "name": pair.key.removingPercentEncoding ?? pair.key,
                "value": pair.value.removingPercentEncoding ?? pair.value
            ]
        }
    }
}
