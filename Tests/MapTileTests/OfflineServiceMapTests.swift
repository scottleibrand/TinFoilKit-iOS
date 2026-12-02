import MapLibre
import XCTest
@testable import TinfoilKit

final class OfflineServiceMapTests: XCTestCase {
    func testReplacingRegionalBasemapChangesItsRenderURLWithoutChangingSelection() throws {
        let files = FileManager.default
        let fixture = try XCTUnwrap(Bundle.main.url(
            forResource: "seattle", withExtension: "pmtiles", subdirectory: "map-assets"
        ))
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: directory) }
        let bundleID = UUID()
        let installed = directory.appendingPathComponent(bundleID.uuidString, isDirectory: true)
        let replacement = directory.appendingPathComponent("replacement", isDirectory: true)
        for folder in [installed, replacement] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.copyItem(at: fixture, to: folder.appendingPathComponent("basemap.pmtiles"))
        }
        let archive = installed.appendingPathComponent("basemap.pmtiles")
        let original = try OfflineMap(archive: archive, title: "Regional map", regionalBundleID: bundleID)
        func renderURL(_ map: OfflineMap) throws -> URL {
            let style = OfflineMapStyle(seed: map, downloadedTiles: directory)
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(style.json(tileRevision: 0).utf8)) as? [String: Any]
            )
            let sources = try XCTUnwrap(json["sources"] as? [String: [String: Any]])
            let source = try XCTUnwrap(sources["installed"]?["url"] as? String)
            return try XCTUnwrap(URL(string: String(source.dropFirst("pmtiles://".count))))
        }

        let originalURL = try renderURL(original)
        XCTAssertNotEqual(originalURL, archive)
        let originalInode = try files.attributesOfItem(atPath: archive.path)[.systemFileNumber] as? NSNumber
        XCTAssertNotNil(originalInode)
        XCTAssertEqual(try files.attributesOfItem(atPath: originalURL.path)[.systemFileNumber] as? NSNumber,
                       originalInode)

        try files.moveItem(at: installed, to: directory.appendingPathComponent("retired"))
        try files.moveItem(at: replacement, to: installed)
        let repaired = try OfflineMap(archive: archive, title: "Regional map", regionalBundleID: bundleID)
        let repairedURL = try renderURL(repaired)
        XCTAssertEqual(repaired.id, original.id)
        XCTAssertNotEqual(repairedURL, originalURL)
        XCTAssertEqual(try renderURL(repaired), repairedURL)
        XCTAssertEqual(try files.attributesOfItem(atPath: repairedURL.path)[.systemFileNumber] as? NSNumber,
                       try files.attributesOfItem(atPath: archive.path)[.systemFileNumber] as? NSNumber)
    }

    @MainActor
    func testLocalServiceSymbolsRenderFromInstalledAndSavedTilesAfterStyleReload() async throws {
        let fixture = try XCTUnwrap(Bundle.main.url(
            forResource: "seattle", withExtension: "pmtiles", subdirectory: "map-assets"
        ))
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let installed = try OfflineMap(archive: fixture, title: "Seattle area")
        let initial = OfflineMapStyle(seed: installed, downloadedTiles: directory)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        let map = MLNMapView(frame: window.bounds, styleJSON: #"{"version":8,"sources":{},"layers":[]}"#)
        let delegate = ServiceStyleDelegate()
        map.delegate = delegate
        map.styleJSON = try initial.json(tileRevision: 0)
        controller.view = map
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            map.delegate = nil
            window.isHidden = true
            previous?.makeKey()
        }

        let center = CLLocationCoordinate2D(latitude: 47.608680, longitude: -122.322662)
        map.setCenter(center, zoomLevel: 12, animated: false)
        let overviewLoaded = try await waitFor {
            delegate.loadedSourceIDs.contains("installed")
                && !map.visibleFeatures(in: map.bounds, styleLayerIdentifiers: ["installed-roads"]).isEmpty
        }
        XCTAssertTrue(overviewLoaded, "The installed map should render. \(delegate.failure ?? "")")
        let firstStyle = try XCTUnwrap(map.style)
        XCTAssertNotNil(firstStyle.layer(withIdentifier: "installed-tfk-service-medical"))
        try assertLocalImages(in: firstStyle)
        XCTAssertTrue(map.visibleFeatures(in: map.bounds, styleLayerIdentifiers: ["installed-tfk-service-medical"]).isEmpty)

        map.setCenter(center, zoomLevel: 15, animated: false)
        let installedService = try await waitFor { self.hasFirstHillHospital(in: map, source: "installed") }
        XCTAssertTrue(installedService, "The installed PMTiles must render Swedish First Hill Medical Center at zoom 15.")

        // Save a real tile from the bundled file without using a network source.
        let store = ExploredMapTiles(directory: directory, source: fixture)
        let hospitalTile = MapTile(zoom: 15, x: 5249, y: 11443)
        let saved = await store.save(hospitalTile, seed: nil, download: true)
        XCTAssertEqual(saved, .saved)
        let savedOnly = OfflineMapStyle(seed: nil, downloadedTiles: directory)
        map.styleJSON = try savedOnly.json(tileRevision: 1)

        let downloadedService = try await waitFor {
            delegate.loadedSourceIDs.contains("downloaded-1") && self.hasFirstHillHospital(in: map, source: "downloaded")
        }
        XCTAssertTrue(downloadedService, "The saved local tile should render its medical icon after changing styles.")
        let point = map.convert(center, toPointTo: map)
        let service = try XCTUnwrap(MapServiceSelection.at(point, in: map))
        XCTAssertEqual(service.name, "Swedish First Hill Medical Center")
        XCTAssertEqual(service.latitude, center.latitude, accuracy: 0.0002)
        XCTAssertEqual(service.longitude, center.longitude, accuracy: 0.0002)
        let reloadedStyle = try XCTUnwrap(map.style)
        XCTAssertNil(reloadedStyle.layer(withIdentifier: "installed-tfk-service-medical"))
        XCTAssertNotNil(reloadedStyle.layer(withIdentifier: "downloaded-tfk-service-medical"))
        try assertLocalImages(in: reloadedStyle)
        XCTAssertEqual(map.centerCoordinate.latitude, center.latitude, accuracy: 0.000001)
        XCTAssertEqual(map.centerCoordinate.longitude, center.longitude, accuracy: 0.000001)
        XCTAssertEqual(map.zoomLevel, 15, accuracy: 0.000001)
    }

    @MainActor
    private func hasFirstHillHospital(in map: MLNMapView, source: String) -> Bool {
        map.visibleFeatures(in: map.bounds, styleLayerIdentifiers: ["\(source)-tfk-service-medical"])
            .contains { feature in
                feature.attributes["kind"] as? String == "hospital"
                    && feature.attributes["name"] as? String == "Swedish First Hill Medical Center"
            }
    }

    @MainActor
    private func assertLocalImages(in style: MLNStyle) throws {
        let categories = ["medical", "pharmacy", "police", "fire", "fuel", "charging", "groceries",
                          "water", "shelter", "restroom"]
        var bitmaps = Set<Data>()
        for category in categories {
            let name = "tfk-service-\(category)"
            let image = try XCTUnwrap(style.image(forName: name), "Missing local image \(name)")
            XCTAssertGreaterThan(image.size.width, 0)
            XCTAssertEqual(image.size.width, image.size.height)
            bitmaps.insert(try XCTUnwrap(image.pngData()))
        }
        XCTAssertEqual(bitmaps.count, categories.count, "Each category has its own icon artwork.")
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(15)
        while !condition(), clock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        return condition()
    }

    private final class ServiceStyleDelegate: NSObject, MLNMapViewDelegate {
        private(set) var loadedSourceIDs: Set<String> = []
        private(set) var failure: String?

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            OfflineServiceIcons.install(in: style)
            loadedSourceIDs.formUnion(style.sources.map(\.identifier))
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            failure = error.localizedDescription
        }

        func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
            OfflineServiceIcons.kinds.first { $0.id == imageName }.map(OfflineServiceIcons.image(for:))
        }
    }
}
