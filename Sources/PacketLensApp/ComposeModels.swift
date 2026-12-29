import Foundation
import PacketLensCore
import SwiftUI

struct ComposeKV: Identifiable, Equatable {
    let id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }

    var isBlank: Bool {
        key.isEmpty && value.isEmpty
    }
}

enum ComposeRequestTab: String, CaseIterable, Identifiable {
    case header = "Header"
    case query = "Query"
    case body = "Body"
    case form = "Form"
    case raw = "Raw"

    var id: String { rawValue }
}

enum ComposeResponseTab: String, CaseIterable, Identifiable {
    case header = "Header"
    case body = "Body"
    case raw = "Raw"

    var id: String { rawValue }
}

struct ReplayResponseResult: Sendable {
    let statusCode: Int
    let reason: String
    let headers: [HTTPHeader]
    let body: Data
    let durationMs: Double
}

enum ComposeTemplate: String, CaseIterable, Identifiable {
    case blankGET = "空白 GET"
    case postJSON = "POST JSON"
    case postForm = "POST 表单"
    case graphQL = "GraphQL"
    case restoreOriginal = "恢复原始请求"

    var id: String { rawValue }
}

enum ComposeKeyValueKind {
    case header
    case query
    case form
}

enum ComposeBodyStatus: Equatable {
    case empty
    case validJSON
    case invalidJSON
    case form
    case text

    var label: String {
        switch self {
        case .empty: "空请求正文"
        case .validJSON: "JSON 有效"
        case .invalidJSON: "JSON 格式错误"
        case .form: "Form 表单"
        case .text: "文本正文"
        }
    }

    var isError: Bool {
        self == .invalidJSON
    }
}

@MainActor
final class ComposeRequestState: ObservableObject {
    @Published private(set) var method: String
    @Published private(set) var url: String
    @Published var headerRows: [ComposeKV]
    @Published var queryRows: [ComposeKV]
    @Published private(set) var bodyText: String
    @Published var formRows: [ComposeKV]
    @Published var rawText: String
    @Published var rawIsValid: Bool = true
    @Published var showsFormConversionHint: Bool = false
    @Published private(set) var bodyStatus: ComposeBodyStatus = .empty
    @Published private(set) var bodyValidationMessage: String?
    private var bodyValidationTask: Task<Void, Never>?
    /// The raw (pre-format) body bytes the breakpoint delivered. Used so that when the
    /// user doesn't edit the body, Continue forwards the original bytes unchanged even
    /// though the editor displays a pretty-printed version.
    private let originalWireBody: Data
    /// The exact text shown on load (possibly pretty-printed JSON). While `bodyText`
    /// still equals this, the user has not edited the body.
    private let initialDisplayBody: String

    private var isSyncing = false
    private let sessionMethods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    init(method: String, url: String, headers: [HTTPHeader], body: Data) {
        let resolvedMethod = method.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "GET"
            : method.uppercased()
        self.method = resolvedMethod
        self.url = url
        let headerPairs = headers.map { ComposeKV(key: $0.name, value: $0.value) }
        self.headerRows = Self.withTrailingBlank(headerPairs)
        let queryPairs = ComposeRequestCodec.queryPairs(from: url).map { ComposeKV(key: $0.key, value: $0.value) }
        self.queryRows = Self.withTrailingBlank(queryPairs)
        let bodyString = Self.displayBody(headers: headers, body: body)
        self.bodyText = bodyString
        self.originalWireBody = body
        self.initialDisplayBody = bodyString
        let formPairs = Self.parseFormPairs(headers: headers, body: bodyString).map { ComposeKV(key: $0.key, value: $0.value) }
        self.formRows = Self.withTrailingBlank(formPairs)
        self.rawText = ComposeRequestCodec.rawRequestText(
            method: resolvedMethod,
            urlString: url,
            headers: headers,
            body: bodyString
        )
    }

    convenience init(draft: ReplayDraft) {
        self.init(
            method: draft.method,
            url: draft.url,
            headers: ComposeRequestState.headers(from: draft.headersText),
            body: Data(draft.bodyText.utf8)
        )
    }

    static func headers(from text: String) -> [HTTPHeader] {
        text.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return HTTPHeader(name: name, value: value)
        }
    }

    // MARK: - Derived values

    var currentHeaders: [HTTPHeader] {
        headerRows.compactMap { row in
            let name = row.key.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return HTTPHeader(name: name, value: row.value)
        }
    }

    var contentType: String? {
        currentHeaders.firstValue(named: "Content-Type")
    }

    var isFormBody: Bool {
        if let contentType, contentType.lowercased().contains("application/x-www-form-urlencoded") {
            return true
        }
        return ComposeRequestCodec.looksLikeFormBody(bodyText)
    }

    /// multipart/form-data 正文以分界线包着各分区，无法安全映射成键值表，编辑时应直接
    /// 修改 Body 文本，因此不显示 Form 页签，避免用户误以为要改这里的键值。
    var isMultipartBody: Bool {
        guard let contentType else { return false }
        return contentType.lowercased().contains("multipart/form-data")
    }

    /// True when the request body looks like JSON, so the Body tab can use the JSON code
    /// editor (folding / search / formatting) instead of a plain text editor.
    var isJSONBody: Bool {
        let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
    }

    var canEditForm: Bool {
        isMultipartBody
            ? false
            : (bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isFormBody)
    }

    var resolvedTarget: ResolvedRequestTarget? {
        ComposeRequestCodec.resolvedTarget(from: url)
    }

    var canSendReplay: Bool {
        resolvedTarget != nil && !method.isEmpty
    }

    var bodyData: Data {
        // If the body text is still exactly what we loaded (no user edits), forward the
        // original wire bytes so pretty-printing JSON in the editor never rewrites traffic.
        if bodyText == initialDisplayBody {
            return originalWireBody
        }
        return Data(bodyText.utf8)
    }

    var requestEdit: BreakpointRequestEdit {
        BreakpointRequestEdit(
            method: method,
            url: url,
            headers: currentHeaders,
            body: bodyData
        )
    }

    // MARK: - Mutations

    func setMethod(_ value: String) {
        guard value != method else { return }
        method = value
    }

    func setURL(_ value: String) {
        guard !isSyncing, value != url else { return }
        let oldURL = url
        url = value
        let pairs = ComposeRequestCodec.queryPairs(from: value).map { ComposeKV(key: $0.key, value: $0.value) }
        let rebuilt = Self.withTrailingBlank(pairs)
        if serialized(pairsFromRows(queryRows)) != serialized(pairs.map { ReplayKeyValuePair(key: $0.key, value: $0.value) }) {
            queryRows = rebuilt
        }
        syncHostHeader(previousURL: oldURL, newURL: value)
        refreshRawText()
    }

    private func syncHostHeader(previousURL: String, newURL: String) {
        guard let oldTarget = ComposeRequestCodec.resolvedTarget(from: previousURL),
              let newTarget = ComposeRequestCodec.resolvedTarget(from: newURL),
              oldTarget.host.caseInsensitiveCompare(newTarget.host) != .orderedSame else {
            return
        }
        guard let index = headerRows.firstIndex(where: { $0.key.caseInsensitiveCompare("Host") == .orderedSame }) else {
            return
        }
        let previousHost = headerRows[index].value.split(separator: ":").first.map(String.init) ?? headerRows[index].value
        guard previousHost.caseInsensitiveCompare(oldTarget.host) == .orderedSame else { return }
        let isDefaultPort = (newTarget.scheme == "http" && newTarget.port == 80)
            || (newTarget.scheme == "https" && newTarget.port == 443)
        headerRows[index].value = isDefaultPort ? newTarget.host : "\(newTarget.host):\(newTarget.port)"
    }

    private func syncContentLengthHeader() {
        guard let index = headerRows.firstIndex(where: { $0.key.caseInsensitiveCompare("Content-Length") == .orderedSame }) else {
            return
        }
        headerRows[index].value = String(bodyText.utf8.count)
    }

    func setBody(_ value: String) {
        guard !isSyncing, value != bodyText else { return }
        bodyText = value
        syncContentLengthHeader()
        if isFormBody || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let pairs = ComposeRequestCodec.formPairs(from: value).map { ComposeKV(key: $0.key, value: $0.value) }
            let rebuilt = Self.withTrailingBlank(pairs)
            if serialized(pairsFromRows(formRows)) != serialized(pairs.map { ReplayKeyValuePair(key: $0.key, value: $0.value) }) {
                formRows = rebuilt
            }
        }
        refreshRawText()
        scheduleBodyValidation(for: value)
    }

    private func scheduleBodyValidation(for value: String) {
        bodyValidationTask?.cancel()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            bodyStatus = .empty
            bodyValidationMessage = nil
            return
        }
        if !(trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) {
            bodyStatus = isFormBody ? .form : .text
            bodyValidationMessage = nil
            return
        }
        bodyValidationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled, self.bodyText == value else { return }
            switch JSONCodeFormatter.validate(value) {
            case .success:
                self.bodyStatus = .validJSON
                self.bodyValidationMessage = nil
            case .failure(let error):
                self.bodyStatus = .invalidJSON
                self.bodyValidationMessage = error.description
            }
        }
    }

    func updateRowKey(kind: ComposeKeyValueKind, id: UUID, value: String) {
        mutateRows(kind: kind) { rows in
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            rows[index].key = value
        }
    }

    func updateRowValue(kind: ComposeKeyValueKind, id: UUID, value: String) {
        mutateRows(kind: kind) { rows in
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
            rows[index].value = value
        }
    }

    func deleteRow(kind: ComposeKeyValueKind, id: UUID) {
        mutateRows(kind: kind) { rows in
            rows.removeAll { $0.id == id }
        }
    }

    func formRowsForDisplay() -> [ComposeKV] {
        formRows
    }

    func convertBodyToForm() {
        guard !canEditForm else { return }
        bodyText = ""
        formRows = [ComposeKV()]
        if !currentHeaders.containsHeader(named: "Content-Type") {
            appendHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
        }
        refreshRawText()
    }

    func applyTemplate(_ template: ComposeTemplate) {
        switch template {
        case .restoreOriginal:
            return
        case .blankGET:
            isSyncing = true
            method = "GET"
            bodyText = ""
            formRows = [ComposeKV()]
            headerRows.removeAll { header in
                let name = header.key.lowercased()
                return name == "content-type" || name == "content-length"
            }
            headerRows = Self.withTrailingBlank(headerRows)
            isSyncing = false
        case .postJSON:
            setMethod("POST")
            setHeader(name: "Content-Type", value: "application/json")
            setBody("{\n  \n}")
        case .postForm:
            setMethod("POST")
            setHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
            setBody("")
            formRows = [ComposeKV()]
        case .graphQL:
            setMethod("POST")
            setHeader(name: "Content-Type", value: "application/json")
            setBody("{\n  \"query\": \"\",\n  \"variables\": {}\n}")
        }
        refreshRawText()
    }

    func setHeader(name: String, value: String) {
        var rows = headerRows.filter { $0.key.caseInsensitiveCompare(name) != .orderedSame }
        rows.insert(ComposeKV(key: name, value: value), at: max(0, rows.count - 1))
        headerRows = Self.withTrailingBlank(rows)
        refreshRawText()
    }

    func refreshRawText() {
        guard !isSyncing else { return }
        rawText = ComposeRequestCodec.rawRequestText(
            method: method,
            urlString: url,
            headers: currentHeaders,
            body: bodyText
        )
        rawIsValid = true
    }

    func applyRaw() {
        guard !isSyncing else { return }
        guard let parsed = ComposeRequestCodec.parseRawRequest(rawText, fallbackURL: url) else {
            rawIsValid = false
            return
        }
        rawIsValid = true
        isSyncing = true
        method = parsed.method
        url = parsed.url
        headerRows = Self.withTrailingBlank(parsed.headers.map { ComposeKV(key: $0.name, value: $0.value) })
        queryRows = Self.withTrailingBlank(
            ComposeRequestCodec.queryPairs(from: parsed.url).map { ComposeKV(key: $0.key, value: $0.value) }
        )
        bodyText = parsed.body
        formRows = Self.withTrailingBlank(
            ComposeRequestCodec.formPairs(from: parsed.body).map { ComposeKV(key: $0.key, value: $0.value) }
        )
        isSyncing = false
        scheduleBodyValidation(for: bodyText)
    }

    func replaceRequest(method: String, url: String, headers: [HTTPHeader], body: Data) {
        isSyncing = true
        self.method = method 
        self.url = url
        headerRows = Self.withTrailingBlank(headers.map { ComposeKV(key: $0.name, value: $0.value) })
        queryRows = Self.withTrailingBlank(
            ComposeRequestCodec.queryPairs(from: url).map { ComposeKV(key: $0.key, value: $0.value) }
        )
        bodyText = Self.displayBody(headers: headers, body: body)
        formRows = Self.withTrailingBlank(
            Self.parseFormPairs(headers: headers, body: bodyText).map { ComposeKV(key: $0.key, value: $0.value) }
        )
        isSyncing = false
        refreshRawText()
        scheduleBodyValidation(for: bodyText)
    }

    // MARK: - Helpers

    private func appendHeader(name: String, value: String) {
        var rows = headerRows
        rows.insert(ComposeKV(key: name, value: value), at: max(0, rows.count - 1))
        headerRows = Self.withTrailingBlank(rows)
    }

    private func mutateRows(kind: ComposeKeyValueKind, _ body: (inout [ComposeKV]) -> Void) {
        switch kind {
        case .header:
            var rows = headerRows
            body(&rows)
            headerRows = Self.withTrailingBlank(rows)
            refreshRawText()
        case .query:
            var rows = queryRows
            body(&rows)
            queryRows = Self.withTrailingBlank(rows)
            applyQueryRowsToURL()
            refreshRawText()
        case .form:
            var rows = formRows
            body(&rows)
            formRows = Self.withTrailingBlank(rows)
            applyFormRowsToBody()
            refreshRawText()
        }
    }

    private func applyQueryRowsToURL() {
        let pairs = queryPairsFromRows()
        let newURL = ComposeRequestCodec.url(url, replacingQueryPairs: pairs)
        guard newURL != url else { return }
        isSyncing = true
        url = newURL
        isSyncing = false
    }

    private func applyFormRowsToBody() {
        let pairs = pairsFromRows(formRows)
        let newBody = ComposeRequestCodec.formBody(from: pairs)
        if newBody != bodyText {
            isSyncing = true
            bodyText = newBody
            isSyncing = false
            syncContentLengthHeader()
            scheduleBodyValidation(for: newBody)
        }
        if !currentHeaders.containsHeader(named: "Content-Type") {
            appendHeader(name: "Content-Type", value: "application/x-www-form-urlencoded")
        }
    }

    private func queryPairsFromRows() -> [ReplayKeyValuePair] {
        pairsFromRows(queryRows)
    }

    private func pairsFromRows(_ rows: [ComposeKV]) -> [ReplayKeyValuePair] {
        rows.compactMap { row in
            let key = row.key.trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return nil }
            return ReplayKeyValuePair(key: key, value: row.value)
        }
    }

    private func serialized(_ pairs: [ReplayKeyValuePair]) -> String {
        ComposeRequestCodec.formBody(from: pairs)
    }

    private static func withTrailingBlank(_ rows: [ComposeKV]) -> [ComposeKV] {
        if let last = rows.last, last.isBlank { return rows }
        return rows + [ComposeKV()]
    }

    private static func displayBody(headers: [HTTPHeader], body: Data) -> String {
        let decoded = HTTPContentDecoder.decodedBody(
            HTTPBody(data: body, byteCount: body.count),
            contentEncoding: headers.firstValue(named: "Content-Encoding")
        ).data
        if let text = String(data: decoded, encoding: .utf8) {
            // Pretty-print JSON bodies so breakpoint editors can fold and inspect them.
            // Formatting preserves key order and original string contents.
            if let pretty = JSONCodeFormatter.prettyPrintedIfValid(text) {
                return pretty
            }
            return text
        }
        return String(decoding: decoded, as: UTF8.self)
    }

    private static func parseFormPairs(headers: [HTTPHeader], body: String) -> [ReplayKeyValuePair] {
        let contentType = headers.firstValue(named: "Content-Type")?.lowercased() ?? ""
        let looksForm = contentType.contains("application/x-www-form-urlencoded")
            || ComposeRequestCodec.looksLikeFormBody(body)
        guard looksForm else { return [] }
        return ComposeRequestCodec.formPairs(from: body)
    }
}

@MainActor
final class ComposeResponseState: ObservableObject {
    @Published var statusCode: Int
    @Published var reason: String
    @Published var headerRows: [ComposeKV]
    @Published var bodyText: String
    @Published var rawText: String
    @Published var rawIsValid: Bool = true
    @Published private(set) var bodyStatus: ComposeBodyStatus = .empty
    @Published private(set) var bodyValidationMessage: String?

    private var isSyncing = false
    private var bodyValidationTask: Task<Void, Never>?

    private let originalWireBody: Data
    private let initialDisplayBody: String

    init(statusCode: Int, reason: String, headers: [HTTPHeader], body: Data) {
        let resolvedReason = reason.isEmpty ? ComposeRequestCodec.defaultReason(for: statusCode) : reason
        let displayBody = Self.displayBody(headers: headers, body: body)
        self.statusCode = statusCode
        self.reason = resolvedReason
        self.headerRows = ComposeResponseState.withTrailingBlank(headers.map { ComposeKV(key: $0.name, value: $0.value) })
        self.bodyText = displayBody
        self.originalWireBody = body
        self.initialDisplayBody = displayBody
        self.rawText = ComposeRequestCodec.rawResponseText(
            statusCode: statusCode,
            reason: resolvedReason,
            headers: headers,
            body: displayBody
        )
        updateBodyStatusImmediately(for: displayBody)
    }

    var currentHeaders: [HTTPHeader] {
        headerRows.compactMap { row in
            let name = row.key.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            return HTTPHeader(name: name, value: row.value)
        }
    }

    /// True when the response body looks like a JSON document (so the JSON code editor
    /// with folding, search and formatting can be shown instead of a plain text editor).
    var isJSONBody: Bool {
        let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
    }

    var responseEdit: BreakpointResponseEdit {
        BreakpointResponseEdit(
            statusCode: statusCode,
            reason: reason,
            headers: currentHeaders,
            body: bodyText == initialDisplayBody ? originalWireBody : Data(bodyText.utf8)
        )
    }

    func setBody(_ value: String) {
        guard !isSyncing, value != bodyText else { return }
        bodyText = value
        refreshRawText()
        scheduleBodyValidation(for: value)
    }

    private func updateBodyStatusImmediately(for value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            bodyStatus = .empty
            bodyValidationMessage = nil
        } else if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if case .failure(let error) = JSONCodeFormatter.validate(value) {
                bodyStatus = .invalidJSON
                bodyValidationMessage = error.description
            } else {
                bodyStatus = .validJSON
                bodyValidationMessage = nil
            }
        } else {
            bodyStatus = .text
            bodyValidationMessage = nil
        }
    }

    private func scheduleBodyValidation(for value: String) {
        bodyValidationTask?.cancel()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            bodyStatus = .empty
            bodyValidationMessage = nil
            return
        }
        if !(trimmed.hasPrefix("{") || trimmed.hasPrefix("[")) {
            bodyStatus = .text
            bodyValidationMessage = nil
            return
        }
        bodyValidationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled, self.bodyText == value else { return }
            switch JSONCodeFormatter.validate(value) {
            case .success:
                self.bodyStatus = .validJSON
                self.bodyValidationMessage = nil
            case .failure(let error):
                self.bodyStatus = .invalidJSON
                self.bodyValidationMessage = error.description
            }
        }
    }

    func updateRowKey(id: UUID, value: String) {
        guard let index = headerRows.firstIndex(where: { $0.id == id }) else { return }
        headerRows[index].key = value
        headerRows = Self.withTrailingBlank(headerRows)
        refreshRawText()
    }

    func updateRowValue(id: UUID, value: String) {
        guard let index = headerRows.firstIndex(where: { $0.id == id }) else { return }
        headerRows[index].value = value
        headerRows = Self.withTrailingBlank(headerRows)
        refreshRawText()
    }

    func deleteRow(id: UUID) {
        headerRows.removeAll { $0.id == id }
        headerRows = Self.withTrailingBlank(headerRows)
        refreshRawText()
    }

    func refreshRawText() {
        guard !isSyncing else { return }
        rawText = ComposeRequestCodec.rawResponseText(
            statusCode: statusCode,
            reason: reason,
            headers: currentHeaders,
            body: bodyText
        )
        rawIsValid = true
    }

    func applyRaw() {
        guard let parsed = ComposeRequestCodec.parseRawResponse(rawText) else {
            rawIsValid = false
            return
        }
        rawIsValid = true
        isSyncing = true
        statusCode = parsed.statusCode
        reason = parsed.reason
        headerRows = Self.withTrailingBlank(parsed.headers.map { ComposeKV(key: $0.name, value: $0.value) })
        bodyText = parsed.body
        isSyncing = false
        scheduleBodyValidation(for: bodyText)
    }

    private static func withTrailingBlank(_ rows: [ComposeKV]) -> [ComposeKV] {
        if let last = rows.last, last.isBlank { return rows }
        return rows + [ComposeKV()]
    }

    private static func displayBody(headers: [HTTPHeader], body: Data) -> String {
        let decoded = HTTPContentDecoder.decodedBody(
            HTTPBody(data: body, byteCount: body.count),
            contentEncoding: headers.firstValue(named: "Content-Encoding")
        ).data
        if let text = String(data: decoded, encoding: .utf8) {
            if let pretty = JSONCodeFormatter.prettyPrintedIfValid(text) {
                return pretty
            }
            return text
        }
        return String(decoding: decoded, as: UTF8.self)
    }
}
