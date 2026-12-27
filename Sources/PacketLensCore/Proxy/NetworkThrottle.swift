import Foundation

final class NetworkThrottleContext: @unchecked Sendable {
    let profile: NetworkConditionProfile
    let upload: NetworkThrottleController
    let download: NetworkThrottleController

    init(profile: NetworkConditionProfile) {
        self.profile = profile
        self.upload = NetworkThrottleController(
            maxKbps: profile.uploadKbps,
            latencyMs: profile.uploadLatencyMs,
            packetLossPercent: profile.uploadPacketLossPercent,
            randomizeBandwidth: profile.randomizeBandwidth
        )
        self.download = NetworkThrottleController(
            maxKbps: profile.downloadKbps,
            latencyMs: profile.downloadLatencyMs,
            packetLossPercent: profile.downloadPacketLossPercent,
            randomizeBandwidth: profile.randomizeBandwidth
        )
    }
}

final class NetworkThrottleController: @unchecked Sendable {
    private let lock = NSLock()
    private let latency: TimeInterval
    private let packetLossPercent: Double
    private let bytesPerSecond: Double
    private var didApplyInitialLatency = false
    private var nextAvailableDate = Date.distantPast

    init(
        maxKbps: Int,
        latencyMs: Int,
        packetLossPercent: Double,
        randomizeBandwidth: Bool
    ) {
        self.latency = max(0, Double(latencyMs) / 1_000)
        self.packetLossPercent = min(100, max(0, packetLossPercent))
        let maxBytesPerSecond = Double(max(0, maxKbps)) * 1_000 / 8
        if maxBytesPerSecond > 0, randomizeBandwidth {
            self.bytesPerSecond = maxBytesPerSecond * Double.random(in: 0.55...1.0)
        } else {
            self.bytesPerSecond = maxBytesPerSecond
        }
    }

    func throttle(_ data: Data) throws {
        guard !data.isEmpty else { return }
        if packetLossPercent >= 100 {
            throw SocketFailure.message("模拟 \(Int(packetLossPercent))% 丢包")
        }

        lock.lock()
        var readyDate = Date()
        if !didApplyInitialLatency {
            didApplyInitialLatency = true
            readyDate = readyDate.addingTimeInterval(latency)
        }

        if packetLossPercent > 0, Double.random(in: 0..<100) < packetLossPercent {
            // TCP 会重传丢失的数据包。这里用额外的重传延迟模拟丢包，保持正文完整。
            readyDate = readyDate.addingTimeInterval(max(0.1, latency * 0.5))
        }

        var waitUntil: Date
        if bytesPerSecond > 0 {
            let startDate = max(readyDate, nextAvailableDate)
            let transferDuration = Double(data.count) / bytesPerSecond
            nextAvailableDate = startDate.addingTimeInterval(transferDuration)
            waitUntil = nextAvailableDate
        } else {
            nextAvailableDate = readyDate
            waitUntil = readyDate
        }
        lock.unlock()

        let interval = waitUntil.timeIntervalSinceNow
        if interval > 0 {
            Thread.sleep(forTimeInterval: interval)
        }
    }
}

final class ThrottledByteStream: ByteStream {
    private let underlying: ByteStream
    private let controller: NetworkThrottleController

    var fileDescriptor: Int32 { underlying.fileDescriptor }

    init(underlying: ByteStream, controller: NetworkThrottleController) {
        self.underlying = underlying
        self.controller = controller
    }

    func read(maxLength: Int) throws -> Data? {
        try underlying.read(maxLength: maxLength)
    }

    func write(_ data: Data) throws {
        try controller.throttle(data)
        try underlying.write(data)
    }

    func shutdown() {
        underlying.shutdown()
    }

    func close() {
        underlying.close()
    }
}
