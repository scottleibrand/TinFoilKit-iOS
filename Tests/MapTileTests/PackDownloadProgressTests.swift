import XCTest
@testable import TinfoilKit

final class PackDownloadProgressTests: XCTestCase {
    func testBatchKeepsLatestSamplePerTransferAndOnlySchedulesOnce() {
        let batch = PackTransfer.ProgressBatch()
        let first = PackTransfer.ProgressSample.ID(key: "first", network: .wifiOnly, taskID: 1)
        let cellular = PackTransfer.ProgressSample.ID(key: "second", network: .cellularAllowed, taskID: 1)
        let replacement = PackTransfer.ProgressSample.ID(key: "first", network: .wifiOnly, taskID: 2)

        XCTAssertTrue(batch.record(.init(id: first, fraction: 0.1)))
        for progress in 2...90 {
            XCTAssertFalse(batch.record(.init(id: first, fraction: Double(progress) / 100)))
        }
        XCTAssertFalse(batch.record(.init(id: cellular, fraction: nil)))
        XCTAssertFalse(batch.record(.init(id: replacement, fraction: 0.03)))

        let samples = batch.take()
        XCTAssertEqual(samples.count, 3)
        XCTAssertTrue(samples.contains(.init(id: first, fraction: 0.9)))
        XCTAssertTrue(samples.contains(.init(id: cellular, fraction: nil)))
        XCTAssertTrue(samples.contains(.init(id: replacement, fraction: 0.03)))
        XCTAssertTrue(batch.record(.init(id: replacement, fraction: 0.05)))
        XCTAssertEqual(batch.take(), [.init(id: replacement, fraction: 0.05)])
        XCTAssertTrue(batch.take().isEmpty)
    }
}
