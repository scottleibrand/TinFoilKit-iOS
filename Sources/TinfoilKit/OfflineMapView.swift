import CoreLocation
import MapLibre
import SwiftUI
import UniformTypeIdentifiers

struct MapOpenRequest: Identifiable {
    struct Route {
        let origin: MapPlace
        let mode: MapTravelMode
    }

    let id = UUID()
    let place: MapPlace
    let route: Route?

    init(place: MapPlace, route: Route? = nil) {
        self.place = place
        self.route = route
    }
}

struct OfflineMapView: View {
    @ObservedObject var household: HouseholdStore
    @Binding var pendingMapRequest: MapOpenRequest?
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var wsdotClosures: WSDOTClosureStore
    @State private var storage = MapStorage()
    @State private var regionStorage = RegionalPlaceStorage()
    @State private var placeRegions: [RegionalPlaceStorage.Installed] = []
    @State private var routeStorage = RegionalRouteStore()
    @State private var routingRegions: [RegionalRouteStore.Installed] = []
    @State private var bundleStorage = RegionalBundleStorage()
    @StateObject private var location = MapLocation()
    @StateObject private var spokenGuidance = SpokenRouteGuidance()
    @StateObject private var exploration = MapExploration()
    @StateObject private var areaDownload = MapAreaDownload()
    @AppStorage("lastOfflineMapPosition") private var savedPosition = ""
    @AppStorage(MapDistanceUnits.preferenceKey) private var distanceUnits = MapDistanceUnits.automatic
    @AppStorage(RouteNarrationLanguage.preferenceKey) private var routeLanguage = RouteNarrationLanguage.automatic
    @State private var map: OfflineMap?
    @State private var style: OfflineMapStyle?
    @State private var mapSurfaceID = UUID()
    @State private var choosing = false
    @State private var choosingBundle = false
    @State private var importKind = MapImportKind.tiles
    @State private var searchingPlaces = false
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var marker: MapMarker?
    @State private var viewport: MapViewport?
    @State private var selectedPlace: MapPlace?
    @State private var routeOrigin: MapPlace?
    @State private var routeMode = MapTravelMode.walking
    @State private var route: DisplayedRoute?
    @State private var routeRequest: RouteRequest?
    @State private var planningRoute = false
    @State private var showingSteps = false
    @State private var activeImport: MapImportKind?
    @State private var importTask: Task<Void, Never>?
    @State private var cancellingImport = false
    @State private var pointActions: HouseholdPlace?
    @State private var nearbyServiceOrigin: HouseholdPlace?
    @State private var editingPin: HouseholdPlace?
    @State private var showingBasemaps = false
    @State private var showingPlaceRegions = false
    @State private var showingRoutingPacks = false
    @State private var showingRegionalBundles = false
    @State private var downloadingRegionalBundle = false
    @State private var showingMapDownloads = false
    @State private var showingDistanceUnits = false
    @State private var showingRouteLanguage = false
    @State private var showingMapLegend = false
    @State private var showingBasemapCoverage = false
    @State private var basemapCoverage: BasemapTileCoverage?
    @State private var showingWSDOTClosures = false
    @State private var wsdotRouteResult: WSDOTRouteResult?

    private struct WSDOTRouteKey: Equatable {
        let routeID: UUID
        let checkedAt: Date
    }

    private struct WSDOTRouteResult {
        let key: WSDOTRouteKey
        let status: WSDOTClosureView.RouteStatus
    }

    private var wsdotRouteKey: WSDOTRouteKey? {
        guard wsdotClosures.enabled, let route, let snapshot = wsdotClosures.snapshot else { return nil }
        return WSDOTRouteKey(routeID: route.id, checkedAt: snapshot.checkedAt)
    }

    private var wsdotRouteStatus: WSDOTClosureView.RouteStatus? {
        guard route != nil else { return nil }
        guard let key = wsdotRouteKey, let wsdotRouteResult, wsdotRouteResult.key == key else { return .checking }
        return wsdotRouteResult.status
    }

    private var wsdotRouteButtonTitle: String {
        guard case let .matched(closures)? = wsdotRouteStatus, !closures.isEmpty else {
            return "Route closure advisories"
        }
        return closures.count == 1
            ? "1 saved WSDOT closure near this route"
            : "\(closures.count) saved WSDOT closures near this route"
    }

    private var savedPlaces: [HouseholdPlace] {
        (household.snapshot.home.map { [$0] } ?? []) + household.snapshot.pins
    }

    private var bundledRoutingPacks: [URL] {
        (Bundle.main.urls(forResourcesWithExtension: "tfkroute", subdirectory: "routing-packs") ?? [])
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private var locationIsOffscreen: Bool {
        guard let viewport, let coordinate = location.fix?.coordinate else { return false }
        return !viewport.contains(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private var locationButtonTitle: String {
        if locationIsOffscreen { return "Return to my location" }
        return location.following ? "Stop following" : "Find my location"
    }

    private var placeIndex: URL? {
        guard map?.archive.lastPathComponent == "seattle.pmtiles" else { return nil }
        return Bundle.main.url(forResource: "seattle-places", withExtension: "sqlite", subdirectory: "map-assets")
    }

    private var walkingIndex: URL? {
        guard map?.archive.lastPathComponent == "seattle.pmtiles" else { return nil }
        return Bundle.main.url(forResource: "seattle-walking", withExtension: "sqlite", subdirectory: "map-assets")
    }

    var body: some View {
        navigation
            .onReceive(NotificationCenter.default.publisher(for: .nearbyRegionalAssetInstalled)) { _ in
                Task {
                    do {
                        placeRegions = try await regionStorage.installedIndexes()
                        routingRegions = try await routeStorage.installedPacks()
                    } catch { errorMessage = error.localizedDescription }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .offlineSetupRegionalBundleInstalled)) { notification in
                let repairedBundleID = notification.object as? UUID
                Task {
                    do { try await regionalBundlesChanged(repairedBundleID: repairedBundleID) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
    }

    private var navigation: some View {
        NavigationStack {
            mapContent
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { mapToolbar }
            .confirmationDialog(
                pointActions.map { $0.name == "Dropped pin" ? $0.coordinateText : $0.name } ?? "Map location",
                isPresented: Binding(get: { pointActions != nil }, set: { if !$0 { pointActions = nil } }),
                titleVisibility: .visible,
                presenting: pointActions
            ) { place in
                Button("Pin this place") { editingPin = place }
                if !placeRegions.isEmpty {
                    Button("Find services near here") { nearbyServiceOrigin = place }
                }
                Button("Set as home") {
                    let home = HouseholdPlace(name: "Home", latitude: place.latitude, longitude: place.longitude)
                    do { try household.setHome(home) }
                    catch { errorMessage = error.localizedDescription }
                }
                Button("Copy decimal coordinates") { UIPasteboard.general.string = place.coordinateText }
                Button("Copy degrees, minutes and seconds") {
                    UIPasteboard.general.string = MapCoordinateText.degreesMinutesSeconds(place.coordinate)
                }
                if let destination = MapCoordinateText.googleMapsURL(place.coordinate) {
                    Button("Open in Google Maps") { openURL(destination) }
                }
                if let origin = location.fix?.coordinate ?? household.snapshot.home?.coordinate {
                    if supportsOfflineRoute(from: origin, to: place.coordinate) {
                        Button("Drive here") { routeHere(place, from: origin, mode: .driving) }
                    }
                    if supportsOfflineRoute(from: origin, to: place.coordinate) || walkingIndex != nil {
                        Button("Walk here") { routeHere(place, from: origin, mode: .walking) }
                    }
                }
            } message: { place in
                Text(MapCoordinateText.degreesMinutesSeconds(place.coordinate))
            }
            .sheet(item: $editingPin) { place in
                HouseholdPinEditor(place: place, onSave: household.savePin)
            }
            .sheet(item: $nearbyServiceOrigin) { place in
                MapPlaceSearch(index: nil, regions: placeRegions, origin: place.coordinate,
                               savedPlaces: [], nearbyOriginName: place.name) { result in
                    show(result)
                }
            }
            .sheet(isPresented: $searchingPlaces, onDismiss: { routeOrigin = nil }) {
                placeSearch
            }
            .sheet(isPresented: $planningRoute) { routePlanner }
            .sheet(isPresented: $showingSteps) {
                if let route { steps(for: route) }
            }
            .sheet(isPresented: $showingBasemaps) {
                InstalledBasemapsView(storage: storage, activeMapID: map?.id) { selected in
                    savedPosition = ""
                    setMap(selected)
                }
            }
            .sheet(isPresented: $showingPlaceRegions) {
                InstalledPlaceDataView(storage: regionStorage, regions: $placeRegions)
            }
            .sheet(isPresented: $showingRoutingPacks) {
                InstalledRoutingPacksView(storage: routeStorage, packs: $routingRegions)
            }
            .sheet(isPresented: $showingRegionalBundles) {
                InstalledRegionalBundlesView(storage: bundleStorage) { try await regionalBundlesChanged() }
            }
            .sheet(isPresented: $downloadingRegionalBundle) {
                let center = MapPosition(savedPosition)?.coordinate
                RegionalBundleDownloadView(mapCenter: center.map {
                    MapRoute.Point(latitude: $0.latitude, longitude: $0.longitude)
                })
            }
            .sheet(isPresented: $showingMapDownloads) {
                MapDownloadsView(exploration: exploration, areaDownload: areaDownload, viewport: viewport)
            }
            .sheet(isPresented: $showingDistanceUnits) {
                NavigationStack {
                    Form {
                        Section {
                            ForEach(MapDistanceUnits.allCases) { units in
                                Button {
                                    distanceUnits = units
                                } label: {
                                    HStack {
                                        Text(units.title)
                                        Spacer()
                                        if distanceUnits == units {
                                            Image(systemName: "checkmark")
                                                .accessibilityHidden(true)
                                        }
                                    }
                                }
                                .accessibilityAddTraits(distanceUnits == units ? .isSelected : [])
                                .accessibilityIdentifier("map-distance-\(units.rawValue)")
                            }
                        } footer: {
                            Text("Applies to distance labels and new directions.")
                        }
                    }
                    .navigationTitle("Distance units")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showingDistanceUnits = false } }
                }
            }
            .sheet(isPresented: $showingRouteLanguage) {
                RouteNarrationLanguagePicker(selection: $routeLanguage)
            }
            .sheet(isPresented: $showingMapLegend) { MapServiceLegend() }
            .sheet(isPresented: $showingWSDOTClosures) {
                WSDOTClosureView(store: wsdotClosures, route: Binding(
                    get: { wsdotRouteStatus }, set: { _ in }
                ))
            }
            .onChange(of: location.fix?.timestamp) {
                if let fix = location.fix, selectedPlace == nil || location.following {
                    marker = MapMarker(coordinate: fix.coordinate, title: "Current position")
                }
            }
            .onAppear {
                location.setVisible(true, centerInitially: savedPosition.isEmpty)
                exploration.setVisible(true)
            }
            .onChange(of: route?.id) {
                if let route, route.resumesGuidance {
                    spokenGuidance.start(route.route, mode: route.mode)
                } else {
                    spokenGuidance.stop()
                }
            }
            .task(id: loading ? nil : pendingMapRequest?.id) {
                if !loading, !Task.isCancelled, let request = pendingMapRequest {
                    pendingMapRequest = nil
                    if location.following { location.toggleFollowing() }
                    routeRequest = nil
                    route = nil
                    show(request.place)
                    routeOrigin = request.route?.origin
                    if let route = request.route {
                        routeMode = route.mode
                        startRoute(from: route.origin.coordinate, to: request.place.coordinate, mode: route.mode)
                    }
                }
            }
            .onDisappear {
                location.setVisible(false)
                exploration.setVisible(false)
            }
            .fileImporter(
                isPresented: $choosing,
                allowedContentTypes: importKind.contentTypes
            ) { result in
                beginImport(result, kind: importKind)
            }
            .sheet(isPresented: $choosingBundle) {
                DocumentFolderPicker { folder in
                    choosingBundle = false
                    if let folder { beginImport(.success(folder), kind: .bundle) }
                }
            }
            .alert("Map error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task {
                defer { loading = false }
                guard style == nil else { return }
                do {
                    setMap(try await storage.current())
                    placeRegions = try await regionStorage.installedIndexes()
                }
                catch { errorMessage = error.localizedDescription }
                do { routingRegions = try await routeStorage.installedPacks() }
                catch { errorMessage = error.localizedDescription }
            }
            .onReceive(NotificationCenter.default.publisher(for: .desktopBasemapImported)) { _ in
                Task {
                    do { setMap(try await storage.current()) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .nearbyBasemapInstalled)) { _ in
                Task {
                    do {
                        let current = try await storage.current()
                        if current?.id != map?.id { setMap(current) }
                    } catch { errorMessage = error.localizedDescription }
                }
            }
            .task(id: wsdotRouteKey) { await matchWSDOTClosures() }
            .task(id: showingBasemapCoverage ? style?.id : nil) { await loadBasemapCoverage() }
            .task(id: routeRequest?.id) {
                if let routeRequest { await calculate(routeRequest) }
            }
        }
    }

    @ViewBuilder
    private var mapContent: some View {
        Group {
            if let style {
                MapSurface(
                    style: style,
                    initialPosition: MapPosition(savedPosition) ?? MapPosition(
                        coordinate: map?.center ?? CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
                        zoom: 11
                    ),
                    marker: marker,
                    route: route,
                    closureSnapshot: wsdotClosures.enabled ? wsdotClosures.snapshot : nil,
                    basemapCoverage: basemapCoverage,
                    savedPlaces: savedPlaces,
                    tileRevision: exploration.revision + areaDownload.revision,
                    onViewport: { viewport, position in
                        if self.viewport != viewport { self.viewport = viewport }
                        if savedPosition != position.encoded { savedPosition = position.encoded }
                        exploration.view(viewport, seedURL: style.seed?.archive, styleID: style.id)
                    },
                    onHold: { coordinate in
                        pointActions = HouseholdPlace(name: "Dropped pin", latitude: coordinate.latitude,
                                                      longitude: coordinate.longitude)
                    },
                    onServiceTap: { service in
                        pointActions = HouseholdPlace(name: service.name, latitude: service.latitude, longitude: service.longitude)
                    },
                    onError: { errorMessage = $0.localizedDescription }
                )
                .id(mapSurfaceID)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(alignment: .leading, spacing: 5) {
                        if let message = location.message {
                            Text(message)
                        }
                        HStack {
                            Text(mapTitle).font(.footnote.weight(.semibold))
                            Spacer()
                            Button("Directions", systemImage: "signpost.right") { planningRoute = true }
                                .font(.footnote)
                        }
                        if !placeRegions.isEmpty {
                            Button("Installed place data") { showingPlaceRegions = true }
                                .font(.caption)
                                .disabled(importTask != nil)
                        }
                        Group {
                            switch exploration.status {
                            case .saving:
                                ProgressView("Saving this area").controlSize(.small)
                            case .saved:
                                Text("Available offline")
                            case .incomplete:
                                Button("Retry saving this area") { exploration.retry() }
                            case .unavailable:
                                Text("Incomplete offline coverage")
                            case nil:
                                Color.clear
                            }
                        }
                        .font(.caption)
                        .frame(height: 20)
                        if showingBasemapCoverage, map != nil {
                            if let coverage = basemapCoverage {
                                Text(coverage.lines.isEmpty ? "No installed tiles at zoom \(coverage.zoom)" :
                                     "Installed basemap coverage · zoom \(coverage.zoom)")
                                    .font(.caption)
                            } else {
                                ProgressView("Checking basemap coverage").controlSize(.small)
                            }
                        }
                        importProgress
                        if let routeRequest {
                            ProgressView("Finding \(routeRequest.mode.title.lowercased()) route")
                            if routeRequest.replacesGuidedRoute != nil {
                                Button("Cancel route update", role: .cancel) { self.routeRequest = nil }
                            }
                        } else if let route {
                            Text(route.summary)
                            if !route.route.steps.isEmpty {
                                Button("Route steps") { showingSteps = true }
                                if spokenGuidance.isActive {
                                    Button("Stop spoken directions", systemImage: "speaker.slash") { spokenGuidance.stop() }
                                } else {
                                    Button("Start spoken directions", systemImage: "speaker.wave.2") {
                                        spokenGuidance.start(route.route, mode: route.mode)
                                    }
                                }
                                if let status = spokenGuidance.status {
                                    Text(status).font(.caption)
                                }
                                if spokenGuidance.isOffRoute {
                                    Button("Update route from here", systemImage: "arrow.triangle.turn.up.right.diamond") {
                                        updateGuidedRoute(route)
                                    }
                                }
                            }
                            Button(wsdotRouteButtonTitle, systemImage: "exclamationmark.triangle") {
                                showingWSDOTClosures = true
                            }
                            Button(route.mode == .walking ? "Clear walking route" : "Clear driving route") {
                                self.route = nil
                            }
                        } else if let selectedPlace {
                            Text(selectedPlace.name)
                            if let destination = MapCoordinateText.googleMapsURL(selectedPlace.coordinate) {
                                Link("Open in Google Maps", destination: destination)
                            }
                            if supportsOfflineRoute(from: selectedPlace.coordinate) || walkingIndex != nil {
                                Button("Start walk here") { findDestination(from: selectedPlace, mode: .walking) }
                            }
                            if supportsOfflineRoute(from: selectedPlace.coordinate) {
                                Button("Start drive here") { findDestination(from: selectedPlace, mode: .driving) }
                            }
                        }
                        if route == nil, wsdotClosures.enabled, wsdotClosures.snapshot?.closures.isEmpty == false {
                            Button("Saved WSDOT closure overlay", systemImage: "line.diagonal") {
                                showingWSDOTClosures = true
                            }
                            .font(.caption)
                        }
                        if let attribution = map?.attribution, let license = map?.licenseURL {
                            Link(attribution, destination: license)
                                .font(.caption)
                        }
                        Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                            .font(.caption)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
                }
            } else if loading {
                ProgressView("Opening map")
            } else {
                ContentUnavailableView {
                    Label("No map installed", systemImage: "map")
                } description: {
                    Text("Import a Protomaps PMTiles vector archive to use it offline.")
                } actions: {
                    if importTask == nil {
                        Button("Import map") { chooseImport(.tiles) }
                            .buttonStyle(.borderedProminent)
                        Button("Import regional bundle") { chooseImport(.bundle) }
                        Button("Download regional bundle") { downloadingRegionalBundle = true }
                        Button("Installed regional bundles") { showingRegionalBundles = true }
                    } else {
                        importProgress
                    }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var mapToolbar: some ToolbarContent {
        if style != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Search places", systemImage: "magnifyingglass") { searchingPlaces = true }
                Button(
                    locationButtonTitle,
                    systemImage: location.following ? "location.fill" : "location"
                ) { handleLocationButton() }
                Menu {
                    Button("Map downloads", systemImage: "arrow.down.circle") { showingMapDownloads = true }
                    Button("Distance units", systemImage: "ruler") { showingDistanceUnits = true }
                    Button("Directions language", systemImage: "globe") { showingRouteLanguage = true }
                    Button("Map symbols", systemImage: "map") { showingMapLegend = true }
                    Button(showingBasemapCoverage ? "Hide basemap coverage" : "Show basemap coverage",
                           systemImage: "square.dashed") {
                        showingBasemapCoverage.toggle()
                        if !showingBasemapCoverage { basemapCoverage = nil }
                    }
                    .disabled(map == nil)
                    Button("WSDOT road closures", systemImage: "exclamationmark.triangle") { showingWSDOTClosures = true }
                    Button("Installed basemaps", systemImage: "map") { showingBasemaps = true }
                    Button("Installed place data", systemImage: "list.bullet") { showingPlaceRegions = true }
                    Button("Installed regional bundles", systemImage: "square.stack") { showingRegionalBundles = true }
                    Button("Import map tiles", systemImage: "map") { chooseImport(.tiles) }
                    Button("Import regional bundle", systemImage: "folder") { chooseImport(.bundle) }
                    Button("Download regional bundle", systemImage: "arrow.down") { downloadingRegionalBundle = true }
                        .disabled(importTask != nil)
                    Button("Import regional place data", systemImage: "magnifyingglass") {
                        chooseImport(.places)
                    }
                    Button("Import offline routing pack", systemImage: "signpost.right") { chooseImport(.routing) }
                    ForEach(bundledRoutingPacks, id: \.self) { pack in
                        Button("Install \(pack.deletingPathExtension().lastPathComponent) routing", systemImage: "signpost.right") {
                            beginImport(.success(pack), kind: .routing)
                        }
                    }
                    Button("Installed routing packs", systemImage: "signpost.right") { showingRoutingPacks = true }
                } label: {
                    Label("Import map data", systemImage: "plus")
                }
                .disabled(importTask != nil)
                Menu {
                    if let position = MapPosition(savedPosition) {
                        Button("Save map center", systemImage: "mappin") {
                            let coordinate = position.coordinate
                            pointActions = HouseholdPlace(
                                name: "Dropped pin", latitude: coordinate.latitude, longitude: coordinate.longitude
                            )
                        }
                    }
                    if let selectedPlace {
                        Button("Save \(selectedPlace.name)", systemImage: "bookmark") {
                            pointActions = HouseholdPlace(name: selectedPlace.name, latitude: selectedPlace.latitude,
                                                          longitude: selectedPlace.longitude)
                        }
                    }
                    if let home = household.snapshot.home {
                        Button("Go to home", systemImage: "house") { show(home) }
                    }
                    ForEach(household.snapshot.pins) { pin in
                        Button(pin.name, systemImage: "mappin") { show(pin) }
                    }
                } label: {
                    Label("Saved places", systemImage: "bookmark")
                }
            }
        }
    }

    private var placeSearch: some View {
        MapPlaceSearch(
            index: placeIndex, regions: placeRegions,
            origin: routeOrigin?.coordinate ?? location.fix?.coordinate ?? household.snapshot.home?.coordinate
                ?? MapPosition(savedPosition)?.coordinate,
            savedPlaces: savedPlaces
        ) { place in
            show(place)
            if let origin = routeOrigin {
                routeOrigin = nil
                startRoute(from: origin.coordinate, to: place.coordinate, mode: routeMode)
            }
        }
    }

    private var routePlanner: some View {
        let current = location.fix.map { fix in
            MapPlace(id: "current-position", name: "Current position", kind: MapCoordinateText.decimal(fix.coordinate),
                     latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
        }
        return MapRoutePlanner(index: placeIndex, regions: placeRegions, savedPlaces: savedPlaces,
                               home: household.snapshot.home, currentLocation: current, destination: selectedPlace,
                               coverage: routingRegions.map(\.pack.bounds), walkingPreview: walkingIndex == nil ? nil : map?.bounds) {
            origin, destination, mode in
            if location.following { location.toggleFollowing() }
            show(destination)
            startRoute(from: origin.coordinate, to: destination.coordinate, mode: mode)
        }
    }

    private func chooseImport(_ kind: MapImportKind) {
        guard importTask == nil else { return }
        if kind == .bundle {
            choosingBundle = true
            return
        }
        importKind = kind
        choosing = true
    }

    @ViewBuilder
    private var importProgress: some View {
        if let activeImport {
            ProgressView(cancellingImport ? "Cancelling import" : activeImport.progressLabel)
            Button("Cancel import", role: .cancel) {
                cancellingImport = true
                importTask?.cancel()
            }
            .font(.caption)
            .disabled(cancellingImport)
        }
    }

    private func beginImport(_ result: Result<URL, Error>, kind: MapImportKind) {
        guard importTask == nil else { return }
        activeImport = kind
        importTask = Task {
            defer {
                activeImport = nil
                importTask = nil
                cancellingImport = false
            }
            await install(result, kind: kind)
        }
    }

    private func install(_ result: Result<URL, Error>, kind: MapImportKind) async {
        do {
            let file = try result.get()
            switch kind {
            case .tiles:
                let imported = try await storage.importMap(from: file)
                savedPosition = ""
                setMap(imported)
            case .places:
                _ = try await regionStorage.install(file)
                placeRegions = try await regionStorage.installedIndexes()
            case .routing:
                routeRequest = nil
                _ = try await routeStorage.install(file)
                routingRegions = try await Task { try await routeStorage.installedPacks() }.value
                route = nil
            case .bundle:
                let installed = try await bundleStorage.install(file)
                try await Task { try await regionalBundleInstalled(installed) }.value
            }
        } catch is CancellationError {
        } catch {
            if (error as? CocoaError)?.code != .userCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func regionalBundleInstalled(_ installed: RegionalBundleStorage.Installed) async throws {
        let basemapID = installed.manifest.assets.basemap.map { _ in OfflineMap.regionalID(installed.id) }
        try await regionalBundlesChanged(selecting: basemapID)
    }

    private func regionalBundlesChanged(selecting basemapID: OfflineMap.ID? = nil,
                                        repairedBundleID: UUID? = nil) async throws {
        routeRequest = nil
        route = nil
        async let places = regionStorage.installedIndexes()
        async let routes = routeStorage.installedPacks()
        let (newPlaces, newRoutes) = try await (places, routes)
        placeRegions = newPlaces
        routingRegions = newRoutes
        let currentMap: OfflineMap?
        if let basemapID {
            currentMap = try await storage.selectMap(basemapID)
        } else {
            currentMap = try await storage.current()
        }
        if let repairedBundleID, let currentMap, currentMap.regionalBundleID == repairedBundleID,
           map?.id == currentMap.id {
            map = currentMap
            basemapCoverage = nil
            style = OfflineMapStyle(seed: currentMap, downloadedTiles: ExploredMapTiles.directory)
        } else if map != currentMap {
            savedPosition = ""
            setMap(currentMap)
        }
    }

    private func handleLocationButton() {
        selectedPlace = nil
        if locationIsOffscreen, let fix = location.fix {
            marker = MapMarker(coordinate: fix.coordinate, title: "Current position")
            if !location.following { location.toggleFollowing() }
        } else {
            location.toggleFollowing()
        }
    }

    private func show(_ place: HouseholdPlace) {
        selectedPlace = nil
        marker = MapMarker(coordinate: place.coordinate, title: place.name)
    }

    private func show(_ place: MapPlace) {
        marker = MapMarker(coordinate: place.coordinate, title: place.name)
        selectedPlace = place
    }

    private func setMap(_ map: OfflineMap?) {
        let initialMarker = style == nil ? marker : nil
        let initialSelection = style == nil ? selectedPlace : nil
        self.map = map
        basemapCoverage = nil
        if map == nil { showingBasemapCoverage = false }
        style = OfflineMapStyle(seed: map, downloadedTiles: ExploredMapTiles.directory)
        mapSurfaceID = UUID()
        viewport = nil
        marker = initialMarker
        selectedPlace = initialSelection
        route = nil
        routeRequest = nil
    }

    private func loadBasemapCoverage() async {
        guard showingBasemapCoverage, let map else { return }
        let styleID = style?.id
        do {
            let coverage = try await BasemapTileCoverage.read(for: map)
            try Task.checkCancellation()
            if showingBasemapCoverage, style?.id == styleID { basemapCoverage = coverage }
        } catch {
            guard !Task.isCancelled, showingBasemapCoverage, style?.id == styleID else { return }
            showingBasemapCoverage = false
            errorMessage = error.localizedDescription
        }
    }

    private var mapTitle: String {
        guard let map else { return "Map" }
        if let position = MapPosition(savedPosition), !map.contains(position.coordinate) {
            return "Map"
        }
        return map.title
    }

    private func findDestination(from place: MapPlace, mode: MapTravelMode) {
        routeOrigin = place
        routeMode = mode
        searchingPlaces = true
    }

    private func routeHere(_ place: HouseholdPlace, from origin: CLLocationCoordinate2D, mode: MapTravelMode) {
        marker = MapMarker(coordinate: place.coordinate, title: place.name)
        startRoute(from: origin, to: place.coordinate, mode: mode)
    }

    private func startRoute(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D, mode: MapTravelMode) {
        route = nil
        routeRequest = RouteRequest(
            origin: .init(latitude: origin.latitude, longitude: origin.longitude),
            destination: .init(latitude: destination.latitude, longitude: destination.longitude), mode: mode
        )
    }

    private func updateGuidedRoute(_ displayed: DisplayedRoute) {
        guard route?.id == displayed.id, routeRequest == nil else { return }
        guard let origin = spokenGuidance.recalculationOrigin else {
            errorMessage = "A recent location is needed to update the route."
            return
        }
        routeRequest = RouteRequest(origin: origin, destination: displayed.destination, mode: displayed.mode,
                                    replacesGuidedRoute: displayed.id)
    }

    private func supportsOfflineRoute(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D? = nil) -> Bool {
        let start = MapRoute.Point(latitude: origin.latitude, longitude: origin.longitude)
        let end = destination.map { MapRoute.Point(latitude: $0.latitude, longitude: $0.longitude) }
        return routingRegions.contains { installed in
            let bounds = installed.pack.bounds
            return bounds.contains(start) && (end.map(bounds.contains) ?? true)
        }
    }

    private func calculate(_ request: RouteRequest) async {
        defer { if routeRequest?.id == request.id { routeRequest = nil } }
        let previous = request.replacesGuidedRoute.flatMap { route?.id == $0 ? route : nil }
        let units = previous?.units ?? distanceUnits.resolved()
        let language = previous?.route.languageCode.flatMap(RouteNarrationLanguage.init(rawValue:)) ?? routeLanguage
        do {
            let result: MapRoute
            if request.replacesGuidedRoute != nil || request.mode == .driving
                || supportsOfflineRoute(from: request.origin.coordinate, to: request.destination.coordinate) {
                result = try await routeStorage.route(from: request.origin, to: request.destination,
                                                      mode: request.mode, units: units, language: language)
            } else if request.mode == .walking, let index = walkingIndex {
                let preview = try await Task.detached {
                    try WalkingRouter(index: index).route(
                        from: WalkingRoute.Point(latitude: request.origin.latitude, longitude: request.origin.longitude),
                        to: WalkingRoute.Point(latitude: request.destination.latitude, longitude: request.destination.longitude)
                    )
                }.value
                result = MapRoute(points: preview.points.map {
                    .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                }, steps: [], meters: preview.meters, seconds: nil)
            } else {
                throw RouteError.outsideRegion
            }
            if routeRequest?.id == request.id, !Task.isCancelled {
                if let original = request.replacesGuidedRoute, route?.id != original { return }
                route = DisplayedRoute(route: result, destination: request.destination, mode: request.mode,
                                       units: units,
                                       resumesGuidance: request.replacesGuidedRoute != nil && spokenGuidance.isActive)
            }
        } catch is CancellationError {
        } catch {
            if routeRequest?.id == request.id, !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private func matchWSDOTClosures() async {
        guard let key = wsdotRouteKey, let route, let snapshot = wsdotClosures.snapshot else {
            wsdotRouteResult = nil
            return
        }
        let points = route.route.points
        let task = Task.detached(priority: .utility) { () -> WSDOTClosureView.RouteStatus in
            let coordinates = points.map { WSDOTCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
            guard WSDOTClosureSnapshot.canMatch(route: coordinates) else { return .unavailable }
            return .matched(snapshot.advisories(near: coordinates))
        }
        let status = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard !Task.isCancelled, key == wsdotRouteKey else { return }
        wsdotRouteResult = WSDOTRouteResult(key: key, status: status)
    }

    private func steps(for displayed: DisplayedRoute) -> some View {
        NavigationStack {
            List(displayed.route.steps) { step in
                Button {
                    marker = MapMarker(coordinate: step.start.coordinate, title: step.instruction)
                    showingSteps = false
                } label: {
                    VStack(alignment: .leading) {
                        Text(step.instruction)
                        if step.meters > 0 {
                            Text(displayed.units.format(step.meters))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Route steps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showingSteps = false } }
        }
    }

    private enum MapImportKind {
        case tiles, places, routing, bundle

        var contentTypes: [UTType] {
            let extensions: [String]
            switch self {
            case .tiles: extensions = ["pmtiles"]
            case .places: extensions = ["sqlite", "sqlite3"]
            case .routing: extensions = ["tfkroute"]
            case .bundle: return []
            }
            return extensions.map { UTType(filenameExtension: $0) ?? .data }
        }

        var progressLabel: String {
            switch self {
            case .tiles: "Installing map tiles"
            case .places: "Installing place data"
            case .routing: "Installing routing pack"
            case .bundle: "Installing regional bundle"
            }
        }
    }

    private struct RouteRequest {
        let id = UUID()
        let origin: MapRoute.Point
        let destination: MapRoute.Point
        let mode: MapTravelMode
        var replacesGuidedRoute: UUID? = nil
    }
}

struct MapPosition {
    let coordinate: CLLocationCoordinate2D
    let zoom: Double

    var encoded: String {
        "\(coordinate.latitude),\(coordinate.longitude),\(zoom)"
    }

    init(coordinate: CLLocationCoordinate2D, zoom: Double) {
        self.coordinate = coordinate
        self.zoom = zoom
    }

    init?(_ text: String) {
        let fields = text.split(separator: ",", omittingEmptySubsequences: false)
        let numbers = fields.compactMap { Double($0) }
        guard fields.count == 3, numbers.count == 3, numbers.allSatisfy(\.isFinite),
              (-90...90).contains(numbers[0]), (-180...180).contains(numbers[1]),
              (0...17).contains(numbers[2]) else { return nil }
        self.init(coordinate: CLLocationCoordinate2D(latitude: numbers[0], longitude: numbers[1]), zoom: numbers[2])
    }
}

private struct MapMarker {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D
    let title: String
}

private struct DisplayedRoute {
    let id = UUID()
    let route: MapRoute
    let destination: MapRoute.Point
    let mode: MapTravelMode
    let units: MapDistanceUnits
    let resumesGuidance: Bool

    var summary: String {
        let distance = units.format(route.meters)
        guard let seconds = route.seconds else { return "Walking preview · \(distance)" }
        let time = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return "\(mode.title) · \(distance) · \(time)"
    }
}

private struct RouteNarrationLanguagePicker: View {
    @Binding var selection: RouteNarrationLanguage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var query = ""

    private var choices: [RouteNarrationLanguage] {
        let languages = RouteNarrationLanguage.supported.filter {
            query.isEmpty || $0.title(in: locale).localizedStandardContains(query)
        }.sorted {
            $0.title(in: locale).localizedStandardCompare($1.title(in: locale)) == .orderedAscending
        }
        return query.isEmpty ? [.automatic] + languages : languages
    }

    var body: some View {
        NavigationStack {
            List(choices) { language in
                Button {
                    selection = language
                } label: {
                    HStack {
                        Text(language.title(in: locale))
                        Spacer()
                        if selection == language { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                }
                .accessibilityAddTraits(selection == language ? .isSelected : [])
                .accessibilityIdentifier("route-language-\(language.rawValue)")
            }
            .navigationTitle("Directions language")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

private struct MapSurface: UIViewRepresentable {
    let style: OfflineMapStyle
    let initialPosition: MapPosition
    let marker: MapMarker?
    let route: DisplayedRoute?
    let closureSnapshot: WSDOTClosureSnapshot?
    let basemapCoverage: BasemapTileCoverage?
    let savedPlaces: [HouseholdPlace]
    let tileRevision: Int
    let onViewport: (MapViewport, MapPosition) -> Void
    let onHold: (CLLocationCoordinate2D) -> Void
    let onServiceTap: (MapPlace) -> Void
    let onError: (Error) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(styleID: style.id, tileRevision: tileRevision, closureSnapshot: closureSnapshot,
                    basemapCoverage: basemapCoverage,
                    onViewport: onViewport, onHold: onHold, onServiceTap: onServiceTap, onError: onError)
    }

    func makeUIView(context: Context) -> MLNMapView {
        let viewer = MLNMapView(frame: .zero, styleJSON: #"{"version":8,"sources":{},"layers":[]}"#)
        viewer.delegate = context.coordinator
        do {
            viewer.styleJSON = try style.json(tileRevision: tileRevision)
        } catch {
            DispatchQueue.main.async { onError(error) }
        }
        viewer.logoView.isHidden = true
        viewer.attributionButton.isHidden = true
        viewer.minimumZoomLevel = 0
        viewer.maximumZoomLevel = 17
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.showPointActions(_:))
        )
        viewer.addGestureRecognizer(longPress)
        let serviceTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectService(_:)))
        serviceTap.cancelsTouchesInView = false
        serviceTap.delegate = context.coordinator
        for case let tap as UITapGestureRecognizer in viewer.gestureRecognizers ?? [] where tap.numberOfTapsRequired > 1 {
            serviceTap.require(toFail: tap)
        }
        viewer.addGestureRecognizer(serviceTap)
        viewer.setCenter(initialPosition.coordinate, zoomLevel: initialPosition.zoom, animated: false)
        return viewer
    }

    func updateUIView(_ viewer: MLNMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onViewport = onViewport
        coordinator.onHold = onHold
        coordinator.onServiceTap = onServiceTap
        if coordinator.styleID != style.id || coordinator.tileRevision != tileRevision {
            coordinator.styleID = style.id
            coordinator.tileRevision = tileRevision
            do {
                let json = try style.json(tileRevision: tileRevision)
                coordinator.beginStyleReload()
                viewer.styleJSON = json
            } catch { DispatchQueue.main.async { onError(error) } }
        }
        coordinator.updateClosureSnapshot(closureSnapshot, in: viewer.style)
        coordinator.updateBasemapCoverage(basemapCoverage, in: viewer.style)
        if coordinator.savedPlaces != savedPlaces {
            viewer.removeAnnotations(coordinator.savedAnnotations)
            coordinator.savedPlaces = savedPlaces
            coordinator.savedAnnotations = savedPlaces.map { place in
                let annotation = MLNPointAnnotation()
                annotation.coordinate = place.coordinate
                annotation.title = place.name
                return annotation
            }
            viewer.addAnnotations(coordinator.savedAnnotations)
        }
        if let marker, coordinator.lastMarker != marker.id {
            coordinator.lastMarker = marker.id
            if let old = coordinator.annotation { viewer.removeAnnotation(old) }
            let annotation = MLNPointAnnotation()
            annotation.coordinate = marker.coordinate
            annotation.title = marker.title
            viewer.addAnnotation(annotation)
            coordinator.annotation = annotation
            viewer.setCenter(marker.coordinate, animated: true)
        }
        if coordinator.lastRoute != route?.id {
            coordinator.lastRoute = route?.id
            if let line = coordinator.routeLine { viewer.removeAnnotation(line) }
            coordinator.routeLine = nil
            if let route {
                let coordinates = route.route.points.map(\.coordinate)
                let line = MLNPolyline(coordinates: coordinates, count: UInt(coordinates.count))
                viewer.addAnnotation(line)
                viewer.showAnnotations(
                    [line], edgePadding: UIEdgeInsets(top: 48, left: 36, bottom: 48, right: 36),
                    animated: true, completionHandler: nil
                )
                coordinator.routeLine = line
            }
        }
    }

    final class Coordinator: NSObject, MLNMapViewDelegate, UIGestureRecognizerDelegate {
        let onError: (Error) -> Void
        var onViewport: (MapViewport, MapPosition) -> Void
        var onHold: (CLLocationCoordinate2D) -> Void
        var onServiceTap: (MapPlace) -> Void
        var styleID: UUID
        var tileRevision: Int
        private var publishedViewport = false
        private var closureSnapshot: WSDOTClosureSnapshot?
        private var basemapCoverage: BasemapTileCoverage?
        private var styleIsLoaded = false
        private static let closureSourceID = "tfk-wsdot-closures-source"
        private static let closureLayerID = "tfk-wsdot-closures-lines"
        var lastMarker: UUID?
        var annotation: MLNPointAnnotation?
        var lastRoute: UUID?
        var routeLine: MLNPolyline?
        var savedPlaces: [HouseholdPlace] = []
        var savedAnnotations: [MLNPointAnnotation] = []

        init(styleID: UUID, tileRevision: Int, closureSnapshot: WSDOTClosureSnapshot?,
             basemapCoverage: BasemapTileCoverage?,
             onViewport: @escaping (MapViewport, MapPosition) -> Void,
             onHold: @escaping (CLLocationCoordinate2D) -> Void,
             onServiceTap: @escaping (MapPlace) -> Void,
             onError: @escaping (Error) -> Void) {
            self.styleID = styleID
            self.tileRevision = tileRevision
            self.closureSnapshot = closureSnapshot
            self.basemapCoverage = basemapCoverage
            self.onViewport = onViewport
            self.onHold = onHold
            self.onServiceTap = onServiceTap
            self.onError = onError
        }

        @objc func showPointActions(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = gesture.view as? MLNMapView else { return }
            let coordinate = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            onHold(coordinate)
        }

        @objc func selectService(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map = gesture.view as? MLNMapView,
                  let place = MapServiceSelection.at(gesture.location(in: map), in: map) else { return }
            onServiceTap(place)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UITapGestureRecognizer
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: any Error) {
            onError(error)
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            publishViewport(mapView)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            OfflineServiceIcons.install(in: style)
            styleIsLoaded = true
            applyClosureOverlay(to: style)
            MapBasemapCoverageOverlay.apply(basemapCoverage, to: style)
            publishViewport(mapView)
        }

        func mapView(_ mapView: MLNMapView, didFailToLoadImage imageName: String) -> UIImage? {
            OfflineServiceIcons.kinds.first { $0.id == imageName }.map(OfflineServiceIcons.image(for:))
        }

        func beginStyleReload() {
            styleIsLoaded = false
        }

        func updateClosureSnapshot(_ snapshot: WSDOTClosureSnapshot?, in style: MLNStyle?) {
            guard closureSnapshot?.checkedAt != snapshot?.checkedAt else { return }
            let priorClosures = closureSnapshot?.closures
            closureSnapshot = snapshot
            if styleIsLoaded, priorClosures != snapshot?.closures, let style { applyClosureOverlay(to: style) }
        }

        func updateBasemapCoverage(_ coverage: BasemapTileCoverage?, in style: MLNStyle?) {
            guard basemapCoverage != coverage else { return }
            basemapCoverage = coverage
            if styleIsLoaded, let style { MapBasemapCoverageOverlay.apply(coverage, to: style) }
        }

        private func applyClosureOverlay(to style: MLNStyle) {
            if let layer = style.layer(withIdentifier: Self.closureLayerID) { style.removeLayer(layer) }
            if let source = style.source(withIdentifier: Self.closureSourceID) { style.removeSource(source) }
            guard let closureSnapshot else { return }
            let lines: [MLNShape] = closureSnapshot.closures.flatMap(\.lines).compactMap { line in
                guard line.count > 1 else { return nil }
                let coordinates = line.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                }
                return MLNPolyline(coordinates: coordinates, count: UInt(coordinates.count))
            }
            guard !lines.isEmpty else { return }

            let source = MLNShapeSource(identifier: Self.closureSourceID, shapes: lines, options: nil)
            let layer = MLNLineStyleLayer(identifier: Self.closureLayerID, source: source)
            layer.lineColor = NSExpression(forConstantValue: UIColor.systemOrange)
            layer.lineWidth = NSExpression(forConstantValue: 4)
            layer.lineDashPattern = NSExpression(forConstantValue: [2, 2])
            style.addSource(source)
            if let labelLayer = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
                style.insertLayer(layer, below: labelLayer)
            } else {
                style.addLayer(layer)
            }
        }

        func mapViewDidFinishRenderingMap(_ mapView: MLNMapView, fullyRendered: Bool) {
            if fullyRendered, !publishedViewport { publishViewport(mapView) }
        }

        private func publishViewport(_ mapView: MLNMapView) {
            guard mapView.bounds.width > 0, mapView.bounds.height > 0 else { return }
            publishedViewport = true
            let bounds = mapView.visibleCoordinateBounds
            let viewport = MapViewport(
                west: bounds.sw.longitude, south: bounds.sw.latitude,
                east: bounds.ne.longitude, north: bounds.ne.latitude, zoom: mapView.zoomLevel
            )
            let position = MapPosition(coordinate: mapView.centerCoordinate, zoom: mapView.zoomLevel)
            DispatchQueue.main.async { [weak self] in self?.onViewport(viewport, position) }
        }

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            .systemBlue
        }

        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat {
            4
        }
    }
}

@MainActor
private final class MapLocation: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var fix: CLLocation?
    @Published private(set) var message: String?
    @Published private(set) var following = false
    private let manager = CLLocationManager()
    private var visible = false
    private var hasOpenedMap = false
    private var needsInitialFix = false
    private var requestedAuthorization = false
    private var requestingFix = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
    }

    func toggleFollowing() {
        needsInitialFix = false
        following.toggle()
        if following {
            message = "Finding your position"
            updateTracking()
        } else {
            manager.stopUpdatingLocation()
            requestingFix = false
            message = nil
        }
    }

    func setVisible(_ visible: Bool, centerInitially: Bool = false) {
        self.visible = visible
        if visible, !hasOpenedMap {
            hasOpenedMap = true
            needsInitialFix = centerInitially || manager.authorizationStatus == .notDetermined
        }
        updateTracking()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateTracking()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        requestingFix = false
        guard visible, following || needsInitialFix else { return }
        needsInitialFix = false
        fix = locations.last(where: { $0.horizontalAccuracy >= 0 })
        message = fix == nil ? "Could not get a location." : nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        requestingFix = false
        guard visible, following || needsInitialFix else { return }
        needsInitialFix = false
        message = "Could not get a location."
    }

    private func updateTracking() {
        guard visible, following || needsInitialFix else {
            manager.stopUpdatingLocation()
            requestingFix = false
            return
        }
        switch manager.authorizationStatus {
        case .notDetermined:
            if !requestedAuthorization {
                requestedAuthorization = true
                manager.requestWhenInUseAuthorization()
            }
        case .authorizedAlways, .authorizedWhenInUse:
            if following {
                requestingFix = false
                manager.startUpdatingLocation()
            } else if !requestingFix {
                requestingFix = true
                manager.requestLocation()
            }
        default:
            needsInitialFix = false
            following = false
            message = "Location access is off."
        }
    }
}
