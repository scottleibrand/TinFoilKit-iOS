import XCTest
@testable import TinfoilKit

final class DownloadTransferMeterTests: XCTestCase {
    func testResumedOffsetIsOnlyTheStartingPoint() throws {
        var meter = DownloadTransferMeter()
        meter.record(receivedBytes: 4_000, totalBytes: 10_000, at: 40)
        XCTAssertNil(meter.estimate?.bytesPerSecond)
        meter.record(receivedBytes: 4_500, totalBytes: 10_000, at: 40.5)
        XCTAssertNil(meter.estimate?.remainingSeconds)
        meter.record(receivedBytes: 5_000, totalBytes: 10_000, at: 41)
        let estimate = try XCTUnwrap(meter.estimate)
        XCTAssertEqual(estimate.receivedBytes, 5_000)
        XCTAssertEqual(estimate.bytesPerSecond, 1_000)
        XCTAssertEqual(estimate.remainingSeconds, 5)
    }

    func testIdleProgressExpiresAndRestartsWithoutAnInflatedRate() throws {
        var meter = DownloadTransferMeter()
        meter.record(receivedBytes: 100, totalBytes: 1_000, at: 20)
        meter.record(receivedBytes: 200, totalBytes: 1_000, at: 21)
        meter.record(receivedBytes: 200, totalBytes: 1_000, at: 30)
        let old = try XCTUnwrap(meter.estimate)
        XCTAssertTrue(old.isFresh(at: 33))
        XCTAssertFalse(old.isFresh(at: 34))
        XCTAssertEqual(old.receivedBytes, 200)
        meter.record(receivedBytes: 500, totalBytes: 1_000, at: 34)
        XCTAssertNil(meter.estimate?.bytesPerSecond)
        meter.record(receivedBytes: 600, totalBytes: 1_000, at: 35)
        XCTAssertEqual(meter.estimate?.bytesPerSecond, 100)
    }

    func testChangedLengthOrOffsetClearsTheOldRate() {
        var meter = DownloadTransferMeter()
        meter.record(receivedBytes: 100, totalBytes: 1_000, at: 1)
        meter.record(receivedBytes: 200, totalBytes: 1_000, at: 2)
        meter.record(receivedBytes: 150, totalBytes: 1_000, at: 3)
        XCTAssertNil(meter.estimate?.remainingSeconds)
        meter.record(receivedBytes: 350, totalBytes: 1_000, at: 4)
        XCTAssertEqual(meter.estimate?.bytesPerSecond, 200)
        meter.record(receivedBytes: 400, totalBytes: 2_000, at: 5)
        XCTAssertNil(meter.estimate?.remainingSeconds)
        meter.record(receivedBytes: 10_000, totalBytes: 2_000, at: 6)
        XCTAssertEqual(meter.estimate?.receivedBytes, 2_000)
        XCTAssertNil(meter.estimate?.remainingSeconds)
    }
}
