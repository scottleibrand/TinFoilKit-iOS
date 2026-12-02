import CoreLocation
import Darwin
import Foundation

struct OfflineMap: Equatable, Identifiable, Sendable {
    let archive: URL
    let title: String
    let minLongitude: Double
    let minLatitude: Double
    let maxLongitude: Double
    let maxLatitude: Double
    let maxZoom: UInt8
    var id: String { regionalBundleID.map(Self.regionalID) ?? archive.lastPathComponent }
    let isBundled: Bool
    let regionalBundleID: UUID?
    let attribution: String?
    let licenseURL: URL?

    var canRemove: Bool { !isBundled && regionalBundleID == nil }
    var bounds: RoutingPack.Bounds {
        .init(west: minLongitude, south: minLatitude, east: maxLongitude, north: maxLatitude)
    }

    static func regionalID(_ bundleID: UUID) -> String { "regional-\(bundleID.uuidString)" }

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
    }

    init(archive: URL, title: String, isBundled: Bool = false, regionalBundleID: UUID? = nil,
         attribution: String? = nil, licenseURL: URL? = nil, requiresCompleteLayout: Bool = false) throws {
        let file = try FileHandle(forReadingFrom: archive)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 127), header.count == 127,
              header.prefix(7) == Data("PMTiles".utf8), header[7] == 3,
              header[99] == 1, header[100] <= header[101], header[101] <= 30 else {
            throw MapError.invalidArchive
        }
        func coordinate(_ offset: Int) -> Double {
            let raw = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int32.self) }
            return Double(Int32(littleEndian: raw)) / 10_000_000
        }
        minLongitude = coordinate(102)
        minLatitude = coordinate(106)
        maxLongitude = coordinate(110)
        maxLatitude = coordinate(114)
        maxZoom = header[101]
        guard minLongitude >= -180, maxLongitude <= 180, minLongitude < maxLongitude,
              minLatitude >= -90, maxLatitude <= 90, minLatitude < maxLatitude else {
            throw MapError.invalidArchive
        }
        if regionalBundleID != nil || requiresCompleteLayout {
            try Self.validateLayout(header, fileSize: file.seekToEnd())
        }
        self.archive = archive
        self.title = title
        self.isBundled = isBundled
        self.regionalBundleID = regionalBundleID
        self.attribution = attribution
        self.licenseURL = licenseURL
    }

    private static func validateLayout(_ header: Data, fileSize: UInt64) throws {
        guard header[97...98].allSatisfy({ $0 == 1 || $0 == 2 }) else {
            throw MapError.invalidArchive
        }
        func integer(_ offset: Int) -> UInt64 {
            header.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
        }
        let rootOffset = integer(8)
        let rootLength = integer(16)
        guard rootOffset < 16_384, rootLength > 0, rootLength <= 16_384 - rootOffset, integer(64) > 0 else {
            throw MapError.invalidArchive
        }
        // The header lists root, metadata, leaf and tile sections as offset/length pairs.
        let sections = [8, 24, 40, 56].map { (offset: integer($0), length: integer($0 + 8)) }
        var previousEnd: UInt64 = 127
        for section in sections.filter({ $0.length > 0 }).sorted(by: { $0.offset < $1.offset }) {
            guard section.offset >= previousEnd, section.offset <= fileSize,
                  section.length <= fileSize - section.offset else { throw MapError.invalidArchive }
            previousEnd = section.offset + section.length
        }
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        (minLatitude...maxLatitude).contains(coordinate.latitude)
            && (minLongitude...maxLongitude).contains(coordinate.longitude)
    }

    enum MapError: LocalizedError {
        case invalidArchive, unlistedNearbyBasemap, invalidNearbyBasemap, nearbyChecksumMismatch

        var errorDescription: String? {
            switch self {
            case .invalidArchive: "Choose a PMTiles v3 vector map that uses Mapbox Vector Tiles."
            case .unlistedNearbyBasemap: "This Nearby map is outside the trusted catalog."
            case .invalidNearbyBasemap: "The Nearby map does not match its catalog size, format, or coverage."
            case .nearbyChecksumMismatch: "The Nearby map failed its checksum."
            }
        }
    }
}

struct OfflineMapStyle: Identifiable {
    let id = UUID()
    let seed: OfflineMap?
    let downloadedTiles: URL

    static let serviceLayerIDs = Set(OfflineServiceIcons.kinds.flatMap { kind in
        ["downloaded-\(kind.id)", "installed-\(kind.id)"]
    })

    func json(tileRevision: Int) throws -> String {
        let attributes = "© OpenStreetMap contributors · Protomaps"
        let tileTemplate = downloadedTiles.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            + "/{z}/{x}/{y}.pbf"
        // Give MapLibre a new tile pyramid so an earlier file miss is requested again.
        let downloadedSource = "downloaded-\(tileRevision)"
        var sources: [String: Any] = [
            downloadedSource: ["type": "vector", "tiles": [tileTemplate], "maxzoom": 15, "attribution": attributes]
        ]
        if let seed {
            let attribution = seed.attribution?.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") ?? attributes
            sources["installed"] = ["type": "vector", "url": "pmtiles://" + renderedArchive(seed).absoluteString,
                                    "attribution": attribution]
        }
        var style: [String: Any] = [
            "version": 8,
            "sources": sources,
            "layers": [
                ["id": "background", "type": "background", "paint": ["background-color": "#f2eee6"]],
                layer("landcover", type: "fill", paint: ["fill-color": "#d8e2cf", "fill-opacity": 0.6]),
                layer("landuse", type: "fill", paint: ["fill-color": "#e3e8d8", "fill-opacity": 0.55]),
                layer("water", type: "fill", geometry: "Polygon", paint: ["fill-color": "#add3de"]),
                layer("waterways", type: "line", sourceLayer: "water", geometry: "LineString", paint: [
                    "line-color": "#add3de",
                    "line-width": ["interpolate", ["linear"], ["zoom"], 7, 0.4, 13, 1.2, 17, 2.6]
                ]),
                layer("buildings", type: "fill", paint: ["fill-color": "#d4cbc0"]),
                layer("boundaries", type: "line", paint: ["line-color": "#968e85", "line-width": 0.8]),
                layer("roads", type: "line", paint: [
                    "line-color": "#b49675",
                    "line-width": ["interpolate", ["linear"], ["zoom"], 7, 0.3, 13, 1.4, 17, 3]
                ])
            ] as [[String: Any]]
        ]
        var layers = style["layers"] as? [[String: Any]] ?? []
        let fonts = Bundle.main.url(forResource: "glyphs", withExtension: nil, subdirectory: "map-assets")
        let name = MapServiceSelection.localizedNameExpression
        if let fonts {
            style["glyphs"] = fonts.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                + "/{fontstack}/{range}.pbf"
            layers.append(label("places", sourceLayer: "places", text: name, size: 12))
            layers.append(label("street-names", sourceLayer: "roads", text: name, size: 11,
                                minimumZoom: 13, placement: "line"))
            layers.append(label("address-numbers", sourceLayer: "buildings", text: ["get", "addr_housenumber"],
                                size: 10, minimumZoom: 17, filter: ["==", ["get", "kind"], "address"]))
        }
        layers.append(contentsOf: OfflineServiceIcons.kinds.map { serviceLayer($0, name: fonts == nil ? nil : name) })
        let drawable = Array(layers.dropFirst())
        let sourceIDs = seed == nil ? ["downloaded"] : ["downloaded", "installed"]
        style["layers"] = Array(layers.prefix(1)) + drawable.flatMap { layer in
            sourceIDs.map { source in
                var copy = layer
                copy["id"] = "\(source)-\(layer["id"] as? String ?? "")"
                copy["source"] = source == "downloaded" ? downloadedSource : source
                return copy
            }
        }

        return String(decoding: try JSONSerialization.data(withJSONObject: style), as: UTF8.self)
    }

    private func renderedArchive(_ seed: OfflineMap) -> URL {
        guard seed.regionalBundleID != nil else { return seed.archive }
        var archive = stat()
        guard lstat(seed.archive.path, &archive) == 0, archive.st_mode & S_IFMT == S_IFREG else {
            return seed.archive
        }
        // MapLibre caches the PMTiles directory by URL. An inode-specific hard link
        // gives a repaired archive a fresh URL without copying its data.
        let alias = seed.archive.deletingLastPathComponent()
            .appendingPathComponent("render-\(archive.st_dev)-\(archive.st_ino).pmtiles")
        if link(seed.archive.path, alias.path) == 0 { return alias }
        if errno == EEXIST {
            var existing = stat()
            if lstat(alias.path, &existing) == 0, existing.st_dev == archive.st_dev, existing.st_ino == archive.st_ino {
                return alias
            }
        }
        return seed.archive
    }

    private func serviceLayer(_ kind: OfflineServiceIcons.Kind, name: [Any]?) -> [String: Any] {
        let filter: [Any] = ["all",
            ["in", ["get", "kind"], ["literal", kind.aliases]],
            ["==", ["geometry-type"], "Point"],
            ["<=", ["number", ["get", "min_zoom"], kind.minimumZoom], ["zoom"]]
        ]
        var layout: [String: Any] = [
            "icon-image": kind.id, "icon-size": 0.85,
            "symbol-sort-key": ["number", ["get", "sort_rank"], 1_000]
        ]
        if let name {
            layout["text-field"] = ["step", ["zoom"], "", 15, name]
            layout["text-font"] = ["Noto Sans Regular"]
            layout["text-size"] = 11
            layout["text-anchor"] = "top"
            layout["text-offset"] = [0, 1.15]
            layout["text-optional"] = true
        }
        return [
            "id": kind.id, "type": "symbol", "source-layer": "pois",
            "minzoom": kind.minimumZoom, "filter": filter, "layout": layout,
            "paint": ["text-color": "#342d26", "text-halo-color": "#f2eee6", "text-halo-width": 1]
        ]
    }

    private func label(_ id: String, sourceLayer: String, text: [Any], size: Int, minimumZoom: Int = 0,
                       placement: String = "point", filter: [Any]? = nil) -> [String: Any] {
        var layer: [String: Any] = [
            "id": id, "type": "symbol", "source-layer": sourceLayer, "minzoom": minimumZoom,
            "layout": ["text-field": text, "text-font": ["Noto Sans Regular"], "text-size": size,
                       "symbol-placement": placement],
            "paint": ["text-color": "#342d26", "text-halo-color": "#f2eee6", "text-halo-width": 1]
        ]
        if let filter { layer["filter"] = filter }
        return layer
    }

    private func layer(_ name: String, type: String, sourceLayer: String? = nil, geometry: String? = nil,
                       paint: [String: Any]) -> [String: Any] {
        var layer: [String: Any] = ["id": name, "type": type, "source-layer": sourceLayer ?? name, "paint": paint]
        if let geometry {
            layer["filter"] = ["==", ["geometry-type"], geometry]
        }
        return layer
    }
}

actor MapStorage {
    private static let defaultDirectory = URL.applicationSupportDirectory.appendingPathComponent("Maps", isDirectory: true)
    private let directory: URL
    private let bundledMap: URL?
    private let bundleDirectory: URL?
    private let nearbyEditions: [NearbyBasemapEdition]
    private var legacyArchive: URL { directory.appendingPathComponent("imported.pmtiles") }
    private var selection: URL { directory.appendingPathComponent("current-basemap") }
    private var nearbyDirectory: URL { directory.appendingPathComponent("Nearby", isDirectory: true) }

    init(
        directory: URL? = nil,
        bundledMap: URL? = Bundle.main.url(forResource: "seattle", withExtension: "pmtiles", subdirectory: "map-assets"),
        bundleDirectory: URL? = nil,
        nearbyEditions: [NearbyBasemapEdition] = NearbyBasemapCatalog.editions
    ) {
        self.directory = directory ?? Self.defaultDirectory
        self.bundledMap = bundledMap
        self.bundleDirectory = bundleDirectory ?? (directory == nil ? RegionalBundleStorage.defaultDirectory : nil)
        self.nearbyEditions = nearbyEditions
    }

    func current() throws -> OfflineMap? {
        let maps = try installedMaps()
        if let selected = try? String(contentsOf: selection, encoding: .utf8),
           let map = maps.first(where: { $0.id == selected }) {
            return map
        }
        return maps.first { $0.id == legacyArchive.lastPathComponent }
            ?? maps.first(where: \.isBundled) ?? maps.first
    }

    func installedMaps() throws -> [OfflineMap] {
        var maps: [OfflineMap] = []
        if let bundledMap, let map = try? OfflineMap(archive: bundledMap, title: "Seattle area", isBundled: true) {
            maps.append(map)
        }
        if FileManager.default.fileExists(atPath: directory.path) {
            if let legacy = try? OfflineMap(archive: legacyArchive, title: "Imported map") { maps.append(legacy) }
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            let imports = files.compactMap { archive -> OfflineMap? in
                let stem = archive.deletingPathExtension().lastPathComponent
                guard archive.pathExtension == "pmtiles", stem.count > 37,
                      UUID(uuidString: String(stem.prefix(36))) != nil, stem.dropFirst(36).first == "-",
                      (try? archive.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
                return try? OfflineMap(archive: archive, title: String(stem.dropFirst(37)))
            }
            maps += imports.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        maps += try RegionalBundleStorage.editions(in: bundleDirectory).compactMap(\.basemap)
        maps += nearbyEditions.compactMap(nearbyBasemap)
        return maps
    }

    func nearbyBasemap(_ edition: NearbyBasemapEdition) -> OfflineMap? {
        guard nearbyEditions.contains(edition), Self.isLocalDirectory(directory),
              Self.isLocalDirectory(nearbyDirectory) else { return nil }
        return try? Self.checkedNearbyMap(at: nearbyURL(edition), edition: edition)
    }

    @discardableResult
    func installNearbyBasemap(_ edition: NearbyBasemapEdition, from file: URL) throws -> OfflineMap {
        guard nearbyEditions.contains(edition) else { throw OfflineMap.MapError.unlistedNearbyBasemap }
        let archive = nearbyURL(edition)
        let byteCount = Int64(edition.pin.byteCount)
        guard file.isFileURL, file.standardizedFileURL != archive.standardizedFileURL,
              RegionalDownloadState.regularSize(file) == byteCount else {
            throw OfflineMap.MapError.invalidNearbyBasemap
        }
        try Task.checkCancellation()
        let files = FileManager.default
        if files.fileExists(atPath: directory.path), !Self.isLocalDirectory(directory) {
            throw OfflineMap.MapError.invalidNearbyBasemap
        }
        try prepareDirectory()
        guard Self.isLocalDirectory(directory) else { throw OfflineMap.MapError.invalidNearbyBasemap }
        var folder = nearbyDirectory
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        guard Self.isLocalDirectory(folder) else { throw OfflineMap.MapError.invalidNearbyBasemap }
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)

        // The transfer coordinator exclusively owns this staged file. Keep its resume
        // path intact until the verified bytes can move atomically into Maps.
        _ = try Self.checkedNearbyMap(at: file, edition: edition)
        let hash = try RegionalDownloadState.hash(file, byteCount: byteCount)
        guard RegionalDownloadState.hex(hash) == edition.pin.sha256 else {
            try files.removeItem(at: file)
            throw OfflineMap.MapError.nearbyChecksumMismatch
        }
        guard RegionalDownloadState.regularSize(file) == byteCount else {
            throw OfflineMap.MapError.invalidNearbyBasemap
        }
        try Task.checkCancellation()
        guard rename(file.path, archive.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try Self.checkedNearbyMap(at: archive, edition: edition)
    }

    func selectMap(_ id: OfflineMap.ID) throws -> OfflineMap {
        guard let map = try installedMaps().first(where: { $0.id == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try prepareDirectory()
        try Data(map.id.utf8).write(to: selection, options: .atomic)
        return map
    }

    func removeMap(_ id: OfflineMap.ID) throws {
        guard let map = try installedMaps().first(where: { $0.id == id }), map.canRemove else { return }
        let files = FileManager.default
        try files.removeItem(at: map.archive)
        if (try? String(contentsOf: selection, encoding: .utf8)) == id {
            try? files.removeItem(at: selection)
        }
    }

    func importMap(from source: URL, movingSource: Bool = false) throws -> OfflineMap {
        guard source.isFileURL, source.pathExtension.lowercased() == "pmtiles" else {
            throw OfflineMap.MapError.invalidArchive
        }
        let files = FileManager.default
        try prepareDirectory()
        let staging = StagingCleanup.beginImport(in: directory)
        defer { StagingCleanup.endImport(at: staging) }
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        if movingSource {
            try files.moveItem(at: source, to: staging)
        } else if accessed {
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) {
                do { try files.copyItem(at: $0, to: staging) }
                catch { copyError = error }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
        } else {
            try files.copyItem(at: source, to: staging)
        }
        let sourceName = source.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = sourceName.isEmpty ? "Imported map" : String(sourceName.unicodeScalars.prefix(48))
        let archive = directory.appendingPathComponent("\(UUID().uuidString)-\(title).pmtiles")
        _ = try OfflineMap(archive: staging, title: title)
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: archive)
        do {
            let map = try OfflineMap(archive: archive, title: title)
            try Data(map.id.utf8).write(to: selection, options: .atomic)
            return map
        } catch {
            try? files.removeItem(at: archive)
            throw error
        }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var localDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try localDirectory.setResourceValues(values)
    }

    private func nearbyURL(_ edition: NearbyBasemapEdition) -> URL {
        nearbyDirectory.appendingPathComponent(edition.pin.sha256).appendingPathExtension("pmtiles")
    }

    private static func checkedNearbyMap(at file: URL, edition: NearbyBasemapEdition) throws -> OfflineMap {
        guard RegionalDownloadState.regularSize(file) == Int64(edition.pin.byteCount) else {
            throw OfflineMap.MapError.invalidNearbyBasemap
        }
        let map: OfflineMap
        do {
            map = try OfflineMap(archive: file, title: edition.title, attribution: edition.attribution,
                                 licenseURL: edition.licenseURL, requiresCompleteLayout: true)
        } catch is OfflineMap.MapError {
            throw OfflineMap.MapError.invalidNearbyBasemap
        }
        guard map.bounds == edition.bounds else { throw OfflineMap.MapError.invalidNearbyBasemap }
        return map
    }

    private static func isLocalDirectory(_ directory: URL) -> Bool {
        let path = URL(fileURLWithPath: directory.path)
        let properties = try? path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return properties?.isDirectory == true && properties?.isSymbolicLink == false
    }
}
