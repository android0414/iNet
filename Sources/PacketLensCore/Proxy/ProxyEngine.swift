import Darwin
import Foundation
import Security

public final class ProxyEngine: @unchecked Sendable {
    public let configuration: ProxyConfiguration

    private let certificateAuthority: CertificateAuthority?
    private let upstreamTrustAnchors: [SecCertificate]
    private let mappingStore: MappingRuleStore?
    private let mockStore: MockRuleStore?
    private let networkConditionStore: NetworkConditionStore?
    private let breakpointController: BreakpointController?
    private let annotator: any FlowAnnotating
    private let onFlow: @Sendable (CaptureFlow) -> Void
    private let acceptQueue = DispatchQueue(label: "com.packetlens.proxy.accept", qos: .userInitiated)
    private let stateLock = NSLock()

    private var source: DispatchSourceRead?
    private var listenFD: Int32 = -1
    private var sessions: [UUID: ProxySession] = [:]
    private var sequence = 0
    private var running = false
    public private(set) var boundPort: UInt16 = 0

    public init(
        configuration: ProxyConfiguration,
        certificateAuthority: CertificateAuthority? = nil,
        upstreamTrustAnchors: [SecCertificate] = [],
        mappingStore: MappingRuleStore? = nil,
        mockStore: MockRuleStore? = nil,
        networkConditionStore: NetworkConditionStore? = nil,
        breakpointController: BreakpointController? = nil,
        annotator: any FlowAnnotating,
        onFlow: @escaping @Sendable (CaptureFlow) -> Void
    ) {
        self.configuration = configuration
        self.certificateAuthority = certificateAuthority
        self.upstreamTrustAnchors = upstreamTrustAnchors
        self.mappingStore = mappingStore
        self.mockStore = mockStore
        self.networkConditionStore = networkConditionStore
        self.breakpointController = breakpointController
        self.annotator = annotator
        self.onFlow = onFlow
    }

    deinit {
        stop()
    }

    @discardableResult
    public func start() throws -> UInt16 {
        stateLock.lock()
        guard !running else {
            let port = boundPort
            stateLock.unlock()
            return port
        }
        stateLock.unlock()

        let listener = try SocketSupport.makeListenSocket(host: configuration.listenHost, port: configuration.port)

        stateLock.lock()
        listenFD = listener.fd
        boundPort = listener.port
        running = true
        stateLock.unlock()

        let readSource = DispatchSource.makeReadSource(fileDescriptor: listener.fd, queue: acceptQueue)
        readSource.setEventHandler { [weak self] in
            self?.acceptAvailableConnections()
        }
        readSource.setCancelHandler {
            Darwin.close(listener.fd)
        }
        source = readSource
        readSource.resume()
        return listener.port
    }

    public func stop() {
        stateLock.lock()
        guard running else {
            stateLock.unlock()
            return
        }
        running = false
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        let currentSource = source
        source = nil
        listenFD = -1
        stateLock.unlock()

        for session in activeSessions {
            session.shutdown()
        }
        currentSource?.cancel()
    }

    private func acceptAvailableConnections() {
        while true {
            stateLock.lock()
            let isRunning = running
            let listenerFD = listenFD
            stateLock.unlock()
            guard isRunning, listenerFD >= 0 else { return }

            let client = Darwin.accept(listenerFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                return
            }

            SocketSupport.setNoSigPipe(fd: client)
            SocketSupport.setNonBlocking(fd: client, enabled: false)

            stateLock.lock()
            guard running else {
                stateLock.unlock()
                Darwin.close(client)
                return
            }
            let effectivePort = boundPort
            let session = ProxySession(
                clientFD: client,
                configuration: configuration.withPort(effectivePort),
                nextSequence: { [weak self] in self?.allocateSequence() ?? 0 },
                certificateAuthority: certificateAuthority,
                upstreamTrustAnchors: upstreamTrustAnchors,
                mappingStore: mappingStore,
                mockStore: mockStore,
                networkConditionStore: networkConditionStore,
                breakpointController: breakpointController,
                annotator: annotator,
                onFlow: onFlow,
                onClose: { [weak self] id in self?.removeSession(id: id) }
            )
            sessions[session.id] = session
            stateLock.unlock()

            session.start()
        }
    }

    private func removeSession(id: UUID) {
        stateLock.lock()
        sessions.removeValue(forKey: id)
        stateLock.unlock()
    }

    private func allocateSequence() -> Int {
        stateLock.lock()
        sequence += 1
        let value = sequence
        stateLock.unlock()
        return value
    }
}
