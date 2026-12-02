import Foundation

struct DownloadTransferEstimate: Equatable, Sendable {
    let receivedBytes: Int64
    let totalBytes: Int64
    let bytesPerSecond: Double?
    let measuredAt: TimeInterval

    var remainingSeconds: Double? {
        guard receivedBytes >= 0, totalBytes > receivedBytes,
              let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond > 0 else { return nil }
        return Double(totalBytes - receivedBytes) / bytesPerSecond
    }

    func isFresh(at now: TimeInterval = DownloadTransferMeter.now) -> Bool {
        (0...DownloadTransferMeter.idleLimit).contains(now - measuredAt)
    }
}

struct DownloadTransferMeter: Sendable {
    static let idleLimit: TimeInterval = 12
    private static let clockOrigin = ContinuousClock.now
    static var now: TimeInterval {
        let elapsed = clockOrigin.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    private var baseline: (bytes: Int64, time: TimeInterval)?
    private(set) var estimate: DownloadTransferEstimate?

    mutating func record(receivedBytes: Int64, totalBytes: Int64,
                         at now: TimeInterval = DownloadTransferMeter.now) {
        guard totalBytes > 0, now.isFinite else { return }
        let bytes = min(max(0, receivedBytes), totalBytes)
        guard let previous = estimate, previous.totalBytes == totalBytes,
              bytes >= previous.receivedBytes, now >= previous.measuredAt,
              previous.isFresh(at: now), let start = baseline else {
            baseline = (bytes, now)
            estimate = DownloadTransferEstimate(receivedBytes: bytes, totalBytes: totalBytes,
                                                bytesPerSecond: nil, measuredAt: now)
            return
        }
        guard bytes > previous.receivedBytes else { return }

        let elapsed = now - start.time
        var rate = previous.bytesPerSecond
        if elapsed >= 1 {
            let sample = Double(bytes - start.bytes) / elapsed
            rate = rate.map { $0 * 0.6 + sample * 0.4 } ?? sample
            baseline = (bytes, now)
        }
        estimate = DownloadTransferEstimate(receivedBytes: bytes, totalBytes: totalBytes,
                                            bytesPerSecond: rate, measuredAt: now)
    }
}
