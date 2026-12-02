import CryptoKit
import XCTest
@testable import TinfoilKit

final class RegionalRouteStoreTests: XCTestCase {
    func testRouteStoreReturnsFrenchAndJapaneseWalkingAndDrivingSteps() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let store = RegionalRouteStore(directory: directory)
        let installed = try await store.install(fixture)
        let origin = MapRoute.Point(latitude: 47.50002, longitude: -122.0004)
        let destination = MapRoute.Point(latitude: 47.50003, longitude: -122.0035)
        let french = try XCTUnwrap(RouteNarrationLanguage(rawValue: "fr-FR"))
        let japanese = try XCTUnwrap(RouteNarrationLanguage(rawValue: "ja-JP"))

        for mode in MapTravelMode.allCases {
            let fr = try await store.route(from: origin, to: destination, mode: mode, units: .metric, language: french)
            let ja = try await store.route(installed, from: origin, to: destination, mode: mode,
                                           units: .metric, language: japanese)
            XCTAssertEqual(fr.languageCode, "fr-FR", mode.rawValue)
            XCTAssertEqual(ja.languageCode, "ja-JP", mode.rawValue)
            XCTAssertEqual(fr.points, ja.points, mode.rawValue)
            XCTAssertEqual(fr.meters, ja.meters, accuracy: 0.001, mode.rawValue)
            XCTAssertFalse(fr.steps.isEmpty, mode.rawValue)
            XCTAssertFalse(ja.steps.isEmpty, mode.rawValue)
            XCTAssertNotEqual(fr.steps.map(\.instruction), ja.steps.map(\.instruction), mode.rawValue)
        }
    }

    func testRouteEngineKeepsWalkingAndDrivingDistancesInMetersAcrossUnitChoices() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        try RegionalRouteStore.stagePack(fixture, at: directory) { _ in }
        let engine = try RouteEngine(folder: directory)
        let origin = MapRoute.Point(latitude: 47.50002, longitude: -122.0004)
        let destination = MapRoute.Point(latitude: 47.50003, longitude: -122.0035)

        for mode in MapTravelMode.allCases {
            let metric = try engine.route(from: origin, to: destination, mode: mode, units: .metric)
            let imperial = try engine.route(from: origin, to: destination, mode: mode, units: .imperial)
            XCTAssertEqual(metric.points, imperial.points, mode.rawValue)
            XCTAssertGreaterThan(metric.meters, 100, mode.rawValue)
            XCTAssertEqual(metric.meters, imperial.meters, accuracy: 2, mode.rawValue)
            XCTAssertFalse(metric.steps.isEmpty, mode.rawValue)
            XCTAssertEqual(metric.steps.count, imperial.steps.count, mode.rawValue)
            for (metricStep, imperialStep) in zip(metric.steps, imperial.steps) {
                XCTAssertEqual(metricStep.meters, imperialStep.meters, accuracy: 2, mode.rawValue)
            }
        }
    }

    func testRouteReopensGraphAfterReplacementAtTheSamePath() async throws {
        let files = FileManager.default
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: directory) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let store = RegionalRouteStore(directory: directory)
        let installed = try await store.install(fixture)
        let original = directory.appendingPathComponent("Installed").appendingPathComponent(installed.id.uuidString)
        let replacement = directory.appendingPathComponent("replacement")
        let origin = MapRoute.Point(latitude: 47.50002, longitude: -122.0004)
        let destination = MapRoute.Point(latitude: 47.50003, longitude: -122.0035)

        _ = try await store.route(installed, from: origin, to: destination, mode: .walking)
        try RegionalRouteStore.stagePack(fixture, at: replacement) { _ in }
        try files.moveItem(at: original, to: directory.appendingPathComponent("retired"))
        try files.moveItem(at: replacement, to: original)
        let engineConfig = original.appendingPathComponent("engine.json")
        XCTAssertFalse(files.fileExists(atPath: engineConfig.path))

        let repaired = try await store.route(installed, from: origin, to: destination, mode: .walking)
        XCTAssertFalse(repaired.steps.isEmpty)
        XCTAssertTrue(files.fileExists(atPath: engineConfig.path), "The replacement graph requires a fresh engine.")
    }

    func testMultipleGraphsSurviveRelaunchAndRouteWithMatchingCoverage() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let subset = root.appendingPathComponent("East.tfkroute")
        try makeEasternSubset(of: source, at: subset)

        let folder = root.appendingPathComponent("Graphs", isDirectory: true)
        let store = RegionalRouteStore(directory: folder)
        let original = try await store.install(source)
        let duplicate = try await store.install(source)
        XCTAssertEqual(original.id, duplicate.id)
        let damaged = root.appendingPathComponent("Damaged.tfkroute")
        var bytes = try Data(contentsOf: source)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: damaged)
        do {
            _ = try await store.install(damaged)
            XCTFail("An existing manifest must not bypass checksum verification")
        } catch RouteError.invalidPack {}
        let eastOnly = try await store.install(subset)

        let reopened = RegionalRouteStore(directory: folder)
        let installed = try await reopened.installedPacks()
        XCTAssertEqual(Set(installed.map(\.id)), [original.id, eastOnly.id])
        let east = MapRoute.Point(latitude: 47.50002, longitude: -122.0004)
        let west = MapRoute.Point(latitude: 47.50003, longitude: -122.0035)
        let walk = try await reopened.route(from: east, to: west, mode: .walking)
        let drive = try await reopened.route(from: east, to: west, mode: .driving)
        XCTAssertFalse(walk.steps.isEmpty)
        XCTAssertFalse(drive.steps.isEmpty)
        XCTAssertGreaterThan(drive.meters, 3 * walk.meters, "Driving respects the one-way road")

        try await reopened.remove(original.id)
        let remaining = try await reopened.installedPacks()
        XCTAssertEqual(remaining.map(\.id), [eastOnly.id])
        do {
            _ = try await reopened.route(from: east, to: west, mode: .walking)
            XCTFail("No remaining graph covers both endpoints")
        } catch RouteError.outsideRegion {}
    }

    func testLegacyPackRemainsAvailableAlongsideNewImport() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let store = RegionalRouteStore(directory: folder)
        let original = try await store.install(source)
        let name = original.id.uuidString
        let imported = folder.appendingPathComponent("Installed").appendingPathComponent(name)
        try FileManager.default.moveItem(at: imported, to: folder.appendingPathComponent(name))
        try Data(name.utf8).write(to: folder.appendingPathComponent("current"))

        let subset = folder.appendingPathComponent("East.tfkroute")
        try makeEasternSubset(of: source, at: subset)
        let reopened = RegionalRouteStore(directory: folder)
        let eastOnly = try await reopened.install(subset)
        let packs = try await reopened.installedPacks()
        XCTAssertEqual(Set(packs.map(\.id)), [original.id, eastOnly.id])
    }

    func testNearbyRoutingPreservesOriginalBytesAndLegacySelection() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let raw = try Data(contentsOf: fixture)
        let edition = try nearbyEdition(for: raw)
        let folder = root.appendingPathComponent("Graphs", isDirectory: true)
        let store = RegionalRouteStore(directory: folder, nearbyAssets: [edition])
        let easternSubset = root.appendingPathComponent("East.tfkroute")
        try makeEasternSubset(of: fixture, at: easternSubset)
        let legacy = try await store.install(easternSubset)
        let legacySelection = folder.appendingPathComponent("current")
        let installedFolder = folder.appendingPathComponent("Installed")
        try FileManager.default.moveItem(at: installedFolder.appendingPathComponent(legacy.id.uuidString),
                                         to: folder.appendingPathComponent(legacy.id.uuidString))
        let selected = Data(legacy.id.uuidString.utf8)
        try selected.write(to: legacySelection)
        let oldStage = installedFolder.appendingPathComponent(UUID().uuidString).appendingPathExtension("partial")
        try FileManager.default.createDirectory(at: oldStage, withIntermediateDirectories: false)

        let checkpoint = root.appendingPathComponent("transfer.zim")
        try raw.write(to: checkpoint)
        try await store.installNearbyPack(edition, from: checkpoint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkpoint.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldStage.path))
        XCTAssertEqual(try Data(contentsOf: legacySelection), selected)

        let reopened = RegionalRouteStore(directory: folder, nearbyAssets: [edition])
        let candidates = try await reopened.nearbyRoutingFolders(for: edition)
        XCTAssertEqual(candidates.count, 1)
        let relayFolder = try XCTUnwrap(candidates.first)
        let manifestEnd = routingManifestEnd(in: raw)
        XCTAssertEqual(try Data(contentsOf: relayFolder.appendingPathComponent("manifest.json")), raw[12..<manifestEnd])
        XCTAssertEqual(try Data(contentsOf: relayFolder.appendingPathComponent("tiles.tar")), raw[manifestEnd...])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: relayFolder.path)), ["manifest.json", "tiles.tar"])

        try raw.write(to: checkpoint)
        try await reopened.installNearbyPack(edition, from: checkpoint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: checkpoint.path))
        let afterRetry = try await reopened.nearbyRoutingFolders(for: edition)
        XCTAssertEqual(afterRetry, candidates)
        let east = MapRoute.Point(latitude: 47.50002, longitude: -122.0004)
        let west = MapRoute.Point(latitude: 47.50003, longitude: -122.0035)
        let walk = try await reopened.route(from: east, to: west, mode: .walking)
        XCTAssertFalse(walk.steps.isEmpty)
    }

    func testNearbyRoutingRejectsModifiedOrUnlistedPacksWithoutConsumingTransfers() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let raw = try Data(contentsOf: fixture)
        let known = try nearbyEdition(for: raw)
        var damaged = raw
        damaged[damaged.count - 1] ^= 1
        let damagedEdition = try nearbyEdition(for: damaged)
        let folder = root.appendingPathComponent("Graphs", isDirectory: true)
        let store = RegionalRouteStore(directory: folder, nearbyAssets: [known, damagedEdition])
        let checkpoint = root.appendingPathComponent("transfer.zim")
        try damaged.write(to: checkpoint)

        // First reject a raw checksum mismatch, then reject a graph mismatch inside a pinned container.
        for edition in [known, damagedEdition] {
            do {
                try await store.installNearbyPack(edition, from: checkpoint)
                XCTFail("A modified pack must never be published")
            } catch RouteError.invalidPack {}
            XCTAssertEqual(try Data(contentsOf: checkpoint), damaged)
        }
        let noAssets = RegionalRouteStore(directory: folder, nearbyAssets: [])
        do {
            try await noAssets.installNearbyPack(damagedEdition, from: checkpoint)
            XCTFail("A pack outside the catalog must never be published")
        } catch RouteError.invalidPack {}
        XCTAssertEqual(try Data(contentsOf: checkpoint), damaged)
        let installed = try await store.installedPacks()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Installed").path).isEmpty)
    }

    func testNearbyRoutingSourceFindsAllMatchingStandaloneAndBundleFolders() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let original = try Data(contentsOf: source)
        let edition = try nearbyEdition(for: original)
        let routes = root.appendingPathComponent("Graphs", isDirectory: true)
        let bundles = root.appendingPathComponent("Bundles", isDirectory: true)
        let store = RegionalRouteStore(directory: routes, bundleDirectory: bundles, nearbyAssets: [edition])

        // The published manifest serializes differently from this otherwise identical local version.
        let local = root.appendingPathComponent("Local.tfkroute")
        var alternate = original
        let firstSpace = try XCTUnwrap(alternate[12..<routingManifestEnd(in: original)].firstIndex(of: 0x20))
        alternate[firstSpace] = 0x09
        try alternate.write(to: local)
        let standalone = try await store.install(local)
        let localSource = routes.appendingPathComponent("Installed").appendingPathComponent(standalone.id.uuidString)

        // Build the extracted layout that the normal regional bundle installer publishes.
        let bundleFolder = bundles.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: bundleFolder, withIntermediateDirectories: true)
        let bundleSource = bundleFolder.appendingPathComponent("routing", isDirectory: true)
        try RegionalRouteStore.stagePack(source, at: bundleSource) { try edition.manifest.validate(routing: $0) }
        try JSONEncoder().encode(edition.manifest).write(to: bundleFolder.appendingPathComponent("manifest.json"))
        try Data([0]).write(to: bundleFolder.appendingPathComponent("places.sqlite"))

        let sources = try await store.nearbyRoutingFolders(for: edition)
        XCTAssertEqual(Set(sources.map(\.path)), [localSource.path, bundleSource.path])
    }

    func testGuestDirectionsUseTheInstalledEditionAndSelectedPins() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RegionalRouteStore(directory: directory)
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Synthetic", withExtension: "tfkroute"))
        let installed = try await store.install(source)

        let home = HouseholdPlace(name: "Home", latitude: 47.50002, longitude: -122.0004)
        let pins = (0..<4).map { index in
            HouseholdPlace(name: "Pin \(index)", latitude: 47.50003, longitude: -122.0035)
        }
        let routes = await HouseholdShareDirections.prepare(for: HouseholdSnapshot(home: home, pins: pins), router: store)
        XCTAssertEqual(routes.count, 6)
        XCTAssertEqual(Set(routes.map(\.pinID)), Set(pins.prefix(3).map(\.id)))
        XCTAssertEqual(Set(routes.map(\.modeTitle)), Set(MapTravelMode.allCases.map(\.title)))
        XCTAssertTrue(routes.allSatisfy {
            $0.region == installed.pack.region && $0.edition == installed.pack.dataVersion && !$0.steps.isEmpty
        })

        let withoutHome = await HouseholdShareDirections.prepare(for: HouseholdSnapshot(pins: pins), router: store)
        XCTAssertTrue(withoutHome.isEmpty)
    }

    private func makeEasternSubset(of source: URL, at destination: URL) throws {
        let original = try Data(contentsOf: source)
        let length = original.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian) }
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: original[12..<(12 + length)]) as? [String: Any])
        var bounds = try XCTUnwrap(manifest["bounds"] as? [String: Double])
        bounds["west"] = -122.002
        manifest["bounds"] = bounds
        manifest["region"] = "Eastern routing test fixture"
        let bytes = try JSONSerialization.data(withJSONObject: manifest)
        var size = UInt32(bytes.count).littleEndian
        var result = Data("TFKROUTE".utf8)
        withUnsafeBytes(of: &size) { result.append(contentsOf: $0) }
        result.append(bytes)
        result.append(original.dropFirst(12 + length))
        try result.write(to: destination)
    }

    private func routingManifestEnd(in file: Data) -> Int {
        12 + file.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian) }
    }

    private func nearbyEdition(for raw: Data) throws -> NearbyRegionalAsset {
        let pack = try JSONDecoder().decode(RoutingPack.self, from: raw[12..<routingManifestEnd(in: raw)])
        let digest = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        let base = try XCTUnwrap(URL(string: "https://example.invalid/nearby-routing/"))
        let places = RegionalBundleManifest.Asset(filename: "places.sqlite", url: base.appendingPathComponent("places.sqlite"),
                                                   byteCount: 1, sha256: String(repeating: "0", count: 64))
        let routing = RegionalBundleManifest.Asset(filename: "routing.tfkroute", url: base.appendingPathComponent("routing.tfkroute"),
                                                    byteCount: Int64(raw.count), sha256: digest)
        let manifest = RegionalBundleManifest(
            schemaVersion: 1, region: pack.region, dataVersion: pack.dataVersion, source: pack.source,
            sourceSHA256: pack.sourceSHA256, bounds: pack.bounds, artifactBaseURL: base, attribution: pack.attribution,
            license: pack.license, licenseURL: pack.licenseURL, assets: .init(places: places, routing: routing)
        )
        return NearbyRegionalAsset(
            pin: try XCTUnwrap(NearbyPublicManifest(id: "routing-test", byteCount: raw.count, sha256: digest)),
            kind: .routing, title: pack.region, manifest: manifest, routeGraphSHA256: pack.graphSHA256
        )
    }
}
