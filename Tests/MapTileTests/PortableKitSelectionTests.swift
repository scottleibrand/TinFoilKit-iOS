import Foundation
import XCTest
import ZIMArchive
@testable import TinfoilKit

final class PortableKitSelectionTests: XCTestCase {
    func testPresetsUseCatalogPriorityAndExcludeUnshareableBooks() throws {
        let (starter, weather) = try essentialBooks()
        let unshareable = try XCTUnwrap(PackCatalog.entries.first { !$0.allowsArchiveSharing })
        let privateImport = InstalledArchive(id: UUID(), title: "Private", byteCount: 1, pack: nil)
        let portland = try region("portland-2026-11-21")
        let seattle = try region("seattle-2026-11-21")
        let available = PortableKitExport.Options(
            packs: [privateImport, weather, archive(unshareable.pack), starter],
            regions: [seattle, portland]
        )

        let essentials = PortableKitSelection.options(available, preset: .essentials)
        XCTAssertEqual(essentials.packs, [starter, weather])
        XCTAssertTrue(essentials.regions.isEmpty)

        for preset in [PortableKitSelection.Preset.essentialsAndMaps, .everything] {
            let withMaps = PortableKitSelection.options(available, preset: preset)
            XCTAssertEqual(withMaps.packs, [starter, weather])
            XCTAssertEqual(withMaps.regions.map(\.id), [portland.id, seattle.id])
        }
    }

    func testFitPutsEssentialsFirstAndKeepsWholeRegions() throws {
        let (starter, weather) = try essentialBooks()
        let portland = try region("portland-2026-11-21")
        let seattle = try region("seattle-2026-11-21")
        let available = PortableKitExport.Options(packs: [weather, starter], regions: [seattle, portland])
        let portlandBytes = try XCTUnwrap(PortableKitSelection.contentBytes(.init(packs: [], regions: [portland])))
        XCTAssertGreaterThan(portlandBytes, portland.manifest.assets.downloadByteCount)
        let fullBytes = starter.byteCount + weather.byteCount + portlandBytes

        let smaller = PortableKitSelection.options(available, preset: .everything, fitting: starter.byteCount)
        XCTAssertEqual(smaller.packs, [starter])
        XCTAssertTrue(smaller.regions.isEmpty)

        let fit = PortableKitSelection.options(available, preset: .everything, fitting: fullBytes)
        XCTAssertEqual(fit.packs, [starter, weather])
        XCTAssertEqual(fit.regions.map(\.id), [portland.id])
        XCTAssertEqual(PortableKitSelection.contentBytes(fit), fullBytes)

        let short = PortableKitSelection.options(available, preset: .everything, fitting: fullBytes - 1)
        XCTAssertEqual(short.packs, [starter, weather])
        XCTAssertTrue(short.regions.isEmpty)

        let noSpace = PortableKitSelection.options(available, preset: .everything, fitting: -1)
        XCTAssertTrue(noSpace.packs.isEmpty)
        XCTAssertTrue(noSpace.regions.isEmpty)
    }

    func testCopySizeReturnsUnknownOnOverflow() {
        let enormous = PublishedPack(
            id: "enormous", title: "Synthetic large pack", version: "test",
            source: URL(fileURLWithPath: "/enormous.zim"), sha256: "", sizeEstimate: .max, attribution: ""
        )
        XCTAssertEqual(PortableKitSelection.contentBytes(.init(packs: [archive(enormous)], regions: [])), .max)
        XCTAssertNil(PortableKitSelection.contentBytes(.init(packs: [archive(enormous), archive(enormous)], regions: [])))
    }

    private func essentialBooks() throws -> (InstalledArchive, InstalledArchive) {
        let starter = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "tinfoil-kit-offline-starter" })
        let weather = try XCTUnwrap(PackCatalog.entries.first { $0.pack.id == "nws-weather-safety" })
        return (archive(starter.pack), archive(weather.pack))
    }

    private func archive(_ pack: PublishedPack) -> InstalledArchive {
        .init(id: UUID(), title: pack.title, byteCount: pack.sizeEstimate, pack: pack)
    }

    private func region(_ id: String) throws -> RegionalBundleStorage.Installed {
        let entry = try XCTUnwrap(RegionalBundleCatalog.publishedEntries.first { $0.id == id })
        let manifest = try XCTUnwrap(Bundle.main.url(forResource: id, withExtension: "json", subdirectory: "NearbyRegional"))
        return .init(id: UUID(), manifest: try RegionalBundleManifest.read(from: manifest, matchingSHA256: entry.source.sha256),
                     isUsable: true)
    }
}
