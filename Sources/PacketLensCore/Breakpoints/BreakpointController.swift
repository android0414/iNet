import Foundation

/// Coordinates paused HTTP transactions between proxy sessions and the UI.
public final class BreakpointController: @unchecked Sendable {
    private final class PendingEntry {
        let item: BreakpointPendingItem
        let semaphore = DispatchSemaphore(value: 0)
        var action: BreakpointAction = .abort
        var requestEdit: BreakpointRequestEdit?
        var responseEdit: BreakpointResponseEdit?

        init(item: BreakpointPendingItem) {
            self.item = item
        }
    }

    public let store: BreakpointRuleStore
    private let lock = NSLock()
    private var pending: [UUID: PendingEntry] = [:]
    private var orderedIDs: [UUID] = []
    private var changeHandler: (@Sendable ([BreakpointPendingItem]) -> Void)?

    public init(store: BreakpointRuleStore) {
        self.store = store
    }

    public func setChangeHandler(_ handler: (@Sendable ([BreakpointPendingItem]) -> Void)?) {
        lock.lock()
        changeHandler = handler
        let items = snapshotItemsLocked()
        lock.unlock()
        handler?(items)
    }

    public func matchRule(method: String, target: ResolvedRequestTarget) -> BreakpointRule? {
        BreakpointMatcher.rule(
            forMethod: method,
            target: target,
            configuration: store.snapshot()
        )
    }

    public func pendingItems() -> [BreakpointPendingItem] {
        lock.lock()
        defer { lock.unlock() }
        return snapshotItemsLocked()
    }

    /// Blocks the calling proxy session thread until the user continues, executes, or aborts.
    public func pauseRequest(_ context: BreakpointRequestContext) -> BreakpointRequestDecision {
        let id = UUID()
        let item = BreakpointPendingItem(
            id: id,
            sequence: context.sequence,
            phase: .request,
            ruleID: context.rule.id,
            ruleName: context.rule.name,
            createdAt: Date(),
            clientAddress: context.clientAddress,
            method: context.method,
            url: context.url,
            requestHeaders: context.headers,
            requestBody: context.body,
            requestBytes: context.requestBytes,
            responseStatusCode: nil,
            responseReason: nil,
            responseHeaders: [],
            responseBody: Data(),
            responseBytes: 0,
            continueWillBreakResponse: context.continueWillBreakResponse
        )
        let entry = enqueue(item)
        entry.semaphore.wait()
        return BreakpointRequestDecision(action: entry.action, edit: entry.requestEdit)
    }

    /// Blocks the calling proxy session thread until the user continues, executes, or aborts.
    public func pauseResponse(_ context: BreakpointResponseContext) -> BreakpointResponseDecision {
        let id = UUID()
        let item = BreakpointPendingItem(
            id: id,
            sequence: context.sequence,
            phase: .response,
            ruleID: context.rule.id,
            ruleName: context.rule.name,
            createdAt: Date(),
            clientAddress: context.clientAddress,
            method: context.method,
            url: context.url,
            requestHeaders: context.requestHeaders,
            requestBody: context.requestBody,
            requestBytes: context.requestBytes,
            responseStatusCode: context.statusCode,
            responseReason: context.reason,
            responseHeaders: context.headers,
            responseBody: context.body,
            responseBytes: context.responseBytes,
            continueWillBreakResponse: false
        )
        let entry = enqueue(item)
        entry.semaphore.wait()
        return BreakpointResponseDecision(action: entry.action, edit: entry.responseEdit)
    }

    @discardableResult
    public func resolve(
        id: UUID,
        action: BreakpointAction,
        requestEdit: BreakpointRequestEdit? = nil,
        responseEdit: BreakpointResponseEdit? = nil
    ) -> Bool {
        lock.lock()
        guard let entry = pending.removeValue(forKey: id) else {
            lock.unlock()
            return false
        }
        orderedIDs.removeAll { $0 == id }
        entry.action = action
        entry.requestEdit = requestEdit
        entry.responseEdit = responseEdit
        let handler = changeHandler
        let items = snapshotItemsLocked()
        lock.unlock()

        handler?(items)
        entry.semaphore.signal()
        return true
    }

    public func cancelAll() {
        lock.lock()
        let entries = orderedIDs.compactMap { pending[$0] }
        pending.removeAll()
        orderedIDs.removeAll()
        for entry in entries {
            entry.action = .abort
        }
        let handler = changeHandler
        lock.unlock()

        handler?([])
        for entry in entries {
            entry.semaphore.signal()
        }
    }

    private func enqueue(_ item: BreakpointPendingItem) -> PendingEntry {
        let entry = PendingEntry(item: item)
        lock.lock()
        pending[item.id] = entry
        orderedIDs.append(item.id)
        let handler = changeHandler
        let items = snapshotItemsLocked()
        lock.unlock()
        handler?(items)
        return entry
    }

    private func snapshotItemsLocked() -> [BreakpointPendingItem] {
        orderedIDs.compactMap { pending[$0]?.item }
    }
}
