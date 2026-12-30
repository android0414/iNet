import Foundation

/// Coordinates paused HTTP transactions between proxy sessions and the UI.
public final class BreakpointController: @unchecked Sendable {
    private final class PendingEntry {
        let item: BreakpointPendingItem
        let semaphore = DispatchSemaphore(value: 0)
        var action: BreakpointAction = .abort
        var requestEdit: BreakpointRequestEdit?
        var responseEdit: BreakpointResponseEdit?
        var clientDisconnected = false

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
    ///
    /// When `isClientAlive` is supplied, the wait loop periodically checks it; as soon as the
    /// client disconnects (for example a phone request that timed out while paused) the pending
    /// item is withdrawn and the call returns `.abort`, so the proxy thread is released and no
    /// stale/duplicate breakpoint rows accumulate from client retries.
    public func pauseRequest(
        _ context: BreakpointRequestContext,
        isClientAlive: (@Sendable () -> Bool)? = nil
    ) -> BreakpointRequestDecision {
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
        waitForResolution(entry, id: entry.item.id, isClientAlive: isClientAlive)
        return BreakpointRequestDecision(
            action: entry.action,
            edit: entry.requestEdit,
            clientDisconnected: entry.clientDisconnected
        )
    }

    /// Blocks the calling proxy session thread until the user continues, executes, or aborts.
    /// See `pauseRequest(_:isClientAlive:)` for the client-disconnect behaviour.
    public func pauseResponse(
        _ context: BreakpointResponseContext,
        isClientAlive: (@Sendable () -> Bool)? = nil
    ) -> BreakpointResponseDecision {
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
        waitForResolution(entry, id: entry.item.id, isClientAlive: isClientAlive)
        return BreakpointResponseDecision(
            action: entry.action,
            edit: entry.responseEdit,
            clientDisconnected: entry.clientDisconnected
        )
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

    /// Waits until the pending entry is resolved by the user, or until the client is gone.
    /// Polling every 200 ms keeps the proxy thread responsive to a client disconnect without
    /// busy-waiting. A disconnected client withdraws the pending row and aborts the request.
    private func waitForResolution(
        _ entry: PendingEntry,
        id: UUID,
        isClientAlive: (@Sendable () -> Bool)?
    ) {
        while true {
            if entry.semaphore.wait(timeout: .now() + 0.2) == .success {
                return
            }
            guard let isClientAlive, !isClientAlive() else { continue }
            lock.lock()
            let wasPending = pending.removeValue(forKey: id) != nil
            if wasPending {
                orderedIDs.removeAll { $0 == id }
            }
            let handler = changeHandler
            let items = snapshotItemsLocked()
            lock.unlock()
            if wasPending {
                entry.action = .abort
                entry.clientDisconnected = true
                handler?(items)
                return
            }
            // The user resolved it at the same moment; take the resolved result.
            entry.semaphore.wait()
            return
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
