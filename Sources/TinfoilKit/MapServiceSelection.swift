import CoreLocation
import MapLibre
import SwiftUI

enum MapServiceSelection {
    private static var nameKeys: [String] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        return ["name:" + language, "name", "name:en"]
    }

    static var localizedNameExpression: [Any] {
        ["coalesce"] + nameKeys.map { ["get", $0] } + [""]
    }

    static func at(_ point: CGPoint, in map: MLNMapView) -> MapPlace? {
        // Prefer a symbol directly under the touch, then allow a small hit margin.
        let layers = OfflineMapStyle.serviceLayerIDs
        if let place = map.visibleFeatures(at: point, styleLayerIdentifiers: layers).compactMap(Self.place(for:)).first {
            return place
        }
        let margin = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
        return map.visibleFeatures(in: margin, styleLayerIdentifiers: layers).compactMap(Self.place(for:)).min { left, right in
            func distance(_ coordinate: CLLocationCoordinate2D) -> CGFloat {
                let pin = map.convert(coordinate, toPointTo: map)
                return hypot(pin.x - point.x, pin.y - point.y)
            }
            return distance(left.coordinate) < distance(right.coordinate)
        }
    }

    private static func place(for feature: any MLNFeature) -> MapPlace? {
        let coordinate = feature.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate),
              let alias = feature.attributes["kind"] as? String,
              let kind = OfflineServiceIcons.kinds.first(where: { $0.aliases.contains(alias) }) else { return nil }
        let name = nameKeys.lazy.compactMap { key in
            (feature.attributes[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.isEmpty } ?? kind.title
        return MapPlace(id: "\(kind.id):\(coordinate.latitude),\(coordinate.longitude)", name: name,
                        kind: kind.title, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

struct MapServiceLegend: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(OfflineServiceIcons.kinds, id: \.id) { kind in
                        Label {
                            Text(kind.title)
                        } icon: {
                            Image(uiImage: OfflineServiceIcons.image(for: kind))
                        }
                    }
                } footer: {
                    Text("Tap a service on the map for location actions. Shelter markers show mapped structures. Current emergency shelter status comes from local authorities.")
                }
            }
            .navigationTitle("Map symbols")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
