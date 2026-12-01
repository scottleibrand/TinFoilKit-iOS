import CoreLocation
import MapKit
import SwiftUI

struct DesktopMapAreaPicker: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingCoordinates: Bool
    @State private var camera: MapCameraPosition
    @State private var center: CLLocationCoordinate2D
    @State private var side: DesktopMapAreaGeometry.Side
    @State private var coordinateText: String
    @State private var invalidCoordinates = false

    private let areas: [RoutingPack.Bounds]
    private let home: CLLocationCoordinate2D?
    private let onCopy: (RoutingPack.Bounds, String) -> Void

    init(areas: [RoutingPack.Bounds], home: CLLocationCoordinate2D?, initialCoordinate: CLLocationCoordinate2D?,
         onCopy: @escaping (RoutingPack.Bounds, String) -> Void) {
        let detail = DesktopMapAreaGeometry.detailAreas(areas)
        let starting = DesktopMapAreaGeometry.initialSelection(in: detail, seeds: [initialCoordinate, home].compactMap { $0 })
        self.areas = detail
        self.home = home.flatMap { CLLocationCoordinate2DIsValid($0) ? $0 : nil }
        self.onCopy = onCopy
        _center = State(initialValue: starting.center)
        _side = State(initialValue: starting.side)
        _camera = State(initialValue: Self.position(around: starting.center, side: starting.side))
        _coordinateText = State(initialValue: MapCoordinateText.decimal(starting.center))
    }

    private var box: RoutingPack.Bounds? {
        DesktopMapAreaGeometry.box(around: center, side: side)
    }

    private var canCopy: Bool {
        box.map { DesktopMapAreaGeometry.isCovered($0, by: areas) } == true
    }

    private var coordinatesEdited: Bool {
        coordinateText.trimmingCharacters(in: .whitespacesAndNewlines) != MapCoordinateText.decimal(center)
    }

    var body: some View {
        NavigationStack {
            if areas.isEmpty {
                ContentUnavailableView(
                    "No detail area available", systemImage: "map",
                    description: Text("This desktop kit has no supported detail area to copy.")
                )
                .navigationTitle("Choose map area")
                .toolbar { cancelButton }
            } else {
                Form {
                    Section {
                        preview.listRowInsets(EdgeInsets())
                        Picker("Side length", selection: $side) {
                            ForEach(DesktopMapAreaGeometry.Side.allCases) { option in
                                Text("\(option.rawValue) km").tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("desktop-map-area-size")
                        .onChange(of: side) { _, next in camera = Self.position(around: center, side: next) }
                        Text("About \(side.rawValue) × \(side.rawValue) km")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !canCopy {
                            Label("Move the selection inside one desktop detail area, or choose a smaller size.",
                                  systemImage: "square.dashed")
                                .font(.footnote)
                        }
                    } footer: {
                        Text("Pan the map to move the selection. Dashed outlines show desktop detail coverage.")
                    }
                    Section("Center coordinates") {
                        TextField("Latitude, longitude", text: $coordinateText)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($editingCoordinates)
                            .privacySensitive()
                            .accessibilityIdentifier("desktop-map-area-coordinates")
                            .onSubmit { useCoordinates() }
                            .onChange(of: coordinateText) { invalidCoordinates = false }
                        Button("Use coordinates", action: useCoordinates)
                            .accessibilityIdentifier("desktop-map-area-use-coordinates")
                        if invalidCoordinates {
                            Text("Enter valid latitude and longitude, like 47.6062, -122.3321.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let home {
                            Button("Use Home", systemImage: "house") { move(to: home) }
                                .accessibilityIdentifier("desktop-map-area-home")
                        }
                    }
                }
                .navigationTitle("Choose map area")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    cancelButton
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Copy this area", action: copySelection)
                            .disabled(!canCopy || coordinatesEdited)
                            .accessibilityIdentifier("desktop-map-area-copy")
                    }
                }
            }
        }
    }

    private var cancelButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
    }

    private var preview: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            ForEach(areas.indices, id: \.self) { index in
                MapPolygon(coordinates: DesktopMapAreaGeometry.corners(of: areas[index]))
                    .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            if let box {
                let shade = canCopy ? Color.accentColor : Color.orange
                MapPolygon(coordinates: DesktopMapAreaGeometry.corners(of: box))
                    .foregroundStyle(shade.opacity(0.16))
                    .stroke(shade, lineWidth: 2)
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .onMapCameraChange(frequency: .onEnd) { context in
            let coordinate = context.camera.centerCoordinate
            guard camera.positionedByUser, CLLocationCoordinate2DIsValid(coordinate) else { return }
            center = coordinate
            if !editingCoordinates { coordinateText = MapCoordinateText.decimal(coordinate) }
        }
        .overlay {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(3)
                .background(.regularMaterial, in: Circle())
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(height: 300)
        .accessibilityIdentifier("desktop-map-area-preview")
    }

    private func useCoordinates() {
        guard let coordinates = MapCoordinateText.parse(coordinateText) else {
            invalidCoordinates = true
            return
        }
        move(to: coordinates)
    }

    private func move(to coordinate: CLLocationCoordinate2D) {
        editingCoordinates = false
        invalidCoordinates = false
        center = coordinate
        coordinateText = MapCoordinateText.decimal(coordinate)
        if abs(coordinate.latitude) <= DesktopMapAreaGeometry.latitudeLimit {
            camera = Self.position(around: coordinate, side: side)
        }
    }

    private func copySelection() {
        guard !coordinatesEdited, let box, DesktopMapAreaGeometry.isCovered(box, by: areas) else { return }
        onCopy(box, "\(side.rawValue) km map · \(MapCoordinateText.decimal(center))")
        dismiss()
    }

    private static func position(around coordinate: CLLocationCoordinate2D, side: DesktopMapAreaGeometry.Side) -> MapCameraPosition {
        let center = CLLocationCoordinate2D(
            latitude: min(DesktopMapAreaGeometry.latitudeLimit, max(-DesktopMapAreaGeometry.latitudeLimit, coordinate.latitude)),
            longitude: coordinate.longitude
        )
        let span = Double(side.rawValue) * 1_900
        return .region(MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span))
    }
}

enum DesktopMapAreaGeometry {
    enum Side: Int, CaseIterable, Identifiable {
        case tiny = 1
        case small = 5
        case medium = 15
        case large = 30

        var id: Int { rawValue }
    }

    static let latitudeLimit = 85.05112878
    private static let earthRadiusKilometers = 6_371.0088

    static func detailAreas(_ areas: [RoutingPack.Bounds]) -> [RoutingPack.Bounds] {
        areas.compactMap { source in
            guard source.isValid, source.west < source.east else { return nil }
            let south = max(source.south, -latitudeLimit)
            let north = min(source.north, latitudeLimit)
            guard south < north else { return nil }
            return RoutingPack.Bounds(west: source.west, south: south, east: source.east, north: north)
        }
    }

    static func initialSelection(in areas: [RoutingPack.Bounds], seeds: [CLLocationCoordinate2D])
        -> (center: CLLocationCoordinate2D, side: Side) {
        let centers = areas.map { area in
            CLLocationCoordinate2D(latitude: (area.south + area.north) / 2, longitude: (area.west + area.east) / 2)
        }
        for coordinate in seeds + centers {
            for side in [Side.medium, .small, .tiny] {
                if let box = box(around: coordinate, side: side), isCovered(box, by: areas) {
                    return (coordinate, side)
                }
            }
        }
        return (centers.first ?? CLLocationCoordinate2D(latitude: 0, longitude: 0), .tiny)
    }

    static func box(around center: CLLocationCoordinate2D, side: Side) -> RoutingPack.Bounds? {
        guard CLLocationCoordinate2DIsValid(center), abs(center.latitude) < latitudeLimit else { return nil }
        let latitudeOffset = Double(side.rawValue) / 2 / earthRadiusKilometers * 180 / .pi
        let longitudeOffset = latitudeOffset / cos(center.latitude * .pi / 180)
        let box = RoutingPack.Bounds(west: center.longitude - longitudeOffset, south: center.latitude - latitudeOffset,
                                     east: center.longitude + longitudeOffset, north: center.latitude + latitudeOffset)
        guard box.isValid, box.west < box.east, box.south >= -latitudeLimit, box.north <= latitudeLimit else { return nil }
        return box
    }

    static func isCovered(_ box: RoutingPack.Bounds, by areas: [RoutingPack.Bounds]) -> Bool {
        guard box.isValid, box.west < box.east, box.south >= -latitudeLimit, box.north <= latitudeLimit else { return false }
        return areas.contains { area in
            area.isValid && area.west < area.east && area.west <= box.west && area.east >= box.east
                && area.south <= box.south && area.north >= box.north
        }
    }

    static func corners(of bounds: RoutingPack.Bounds) -> [CLLocationCoordinate2D] {
        [
            .init(latitude: bounds.south, longitude: bounds.west),
            .init(latitude: bounds.south, longitude: bounds.east),
            .init(latitude: bounds.north, longitude: bounds.east),
            .init(latitude: bounds.north, longitude: bounds.west)
        ]
    }
}
