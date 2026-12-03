import XCTest
@testable import TinfoilKit

@MainActor
final class NWPSRiverStoreTests: XCTestCase {
    private let wifi = RegionalUpdateConnection(online: true, metered: false)
    private let cellular = RegionalUpdateConnection(online: true, metered: true)
    private let gauge = NWPSRiverFeed.Gauge(id: "SQUW1", name: "Snoqualmie River", latitude: 47.55, longitude: -121.83)

    func testDiscoveryUsesRoundedHomeOnlyAfterExplicitRequestOnAllowedNetwork() async {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let discovery = Discovery()
        let gauge = gauge
        let store = NWPSRiverStore(directory: directory, client: .init(
            gauges: { latitude, longitude, metered in
                await discovery.record(latitude, longitude, metered)
                return [gauge]
            },
            readings: { _, _ in throw TestError.unavailable }
        ))
        let home = HouseholdPlace(name: "Home", latitude: 47.61234, longitude: -122.34567)
        store.setConnection(cellular, allowMetered: false)
        await store.refresh()
        await store.findGauges(near: home)
        let deniedCalls = await discovery.calls
        XCTAssertTrue(deniedCalls.isEmpty)
        XCTAssertNotNil(store.errorMessage)

        store.setConnection(cellular, allowMetered: true)
        await store.refresh()
        let beforeLookup = await discovery.calls
        XCTAssertTrue(beforeLookup.isEmpty)
        await store.findGauges(near: home)
        let allowedCalls = await discovery.calls
        XCTAssertEqual(allowedCalls, [.init(latitude: 47.61, longitude: -122.35, metered: true)])
        XCTAssertEqual(store.gauges, [gauge])
        XCTAssertTrue(store.hasSearchedGauges)
        XCTAssertNil(store.selectedGauge)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testRestoresSelectionAndReadingsAndKeepsGoodCacheOnRefreshFailure() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = NWPSRiverFeed.Sample(validAt: Date.now.addingTimeInterval(-120), readings: [
            .init(name: "Stage", value: 5.6, unit: "ft")
        ])
        let check = NWPSRiverFeed.Snapshot(gauge: gauge, checkedAt: .now, observation: sample, forecast: nil)
        let store = NWPSRiverStore(directory: directory, client: .init(
            gauges: { _, _, _ in [] },
            readings: { _, _ in check }
        ))
        store.setConnection(wifi, allowMetered: false)
        store.select(gauge)
        await store.refresh()
        XCTAssertEqual(store.snapshot, check)

        let restored = NWPSRiverStore(directory: directory, client: .init(
            gauges: { _, _, _ in [] },
            readings: { _, _ in throw TestError.unavailable }
        ))
        XCTAssertEqual(restored.selectedGauge, gauge)
        XCTAssertEqual(restored.snapshot, check)
        restored.setConnection(wifi, allowMetered: false)
        await restored.refresh()
        XCTAssertNil(restored.errorMessage, "The hourly refresh should skip a recent cache.")
        await restored.refresh(force: true)
        XCTAssertNotNil(restored.errorMessage)
        XCTAssertEqual(restored.snapshot, check)
        XCTAssertEqual(NWPSRiverStore(directory: directory).snapshot, check)
        restored.clearSelection()
        XCTAssertNil(restored.selectedGauge)
        XCTAssertNil(restored.snapshot)
        XCTAssertNil(NWPSRiverStore(directory: directory).selectedGauge)
    }

    func testClearingSelectionDiscardsAnInFlightResultThatIgnoresCancellation() async {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entered = expectation(description: "Started fetching readings")
        let reply = Reply()
        let store = NWPSRiverStore(directory: directory, client: .init(
            gauges: { _, _, _ in [] },
            readings: { _, _ in await reply.wait(entered) }
        ))
        store.select(gauge)
        store.setConnection(wifi, allowMetered: false)
        let refresh = Task { await store.refresh() }
        await fulfillment(of: [entered], timeout: 5)
        store.clearSelection()
        await reply.resolve(.init(gauge: gauge, checkedAt: .now, observation: nil, forecast: nil))
        await refresh.value
        XCTAssertFalse(store.isRefreshing)
        XCTAssertNil(store.selectedGauge)
        XCTAssertNil(store.snapshot)
        XCTAssertNil(NWPSRiverStore(directory: directory).selectedGauge)
    }

    private enum TestError: Error {
        case unavailable
    }

    private actor Discovery {
        struct Call: Equatable, Sendable {
            let latitude: Double
            let longitude: Double
            let metered: Bool
        }

        private(set) var calls: [Call] = []

        func record(_ latitude: Double, _ longitude: Double, _ metered: Bool) {
            calls.append(.init(latitude: latitude, longitude: longitude, metered: metered))
        }
    }

    private actor Reply {
        private var continuation: CheckedContinuation<NWPSRiverFeed.Snapshot, Never>?
        private var pending: NWPSRiverFeed.Snapshot?

        func wait(_ entered: XCTestExpectation) async -> NWPSRiverFeed.Snapshot {
            if let pending { return pending }
            return await withCheckedContinuation { continuation in
                self.continuation = continuation
                entered.fulfill()
            }
        }

        func resolve(_ snapshot: NWPSRiverFeed.Snapshot) {
            if let continuation {
                self.continuation = nil
                continuation.resume(returning: snapshot)
            } else {
                pending = snapshot
            }
        }
    }
}
