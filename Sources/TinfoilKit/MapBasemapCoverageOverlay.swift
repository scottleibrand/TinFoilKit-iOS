import MapLibre
import UIKit

@MainActor
enum MapBasemapCoverageOverlay {
    private static let sourceID = "tfk-basemap-coverage-source"
    private static let layerID = "tfk-basemap-coverage-lines"

    static func apply(_ coverage: BasemapTileCoverage?, to style: MLNStyle) {
        if let layer = style.layer(withIdentifier: layerID) { style.removeLayer(layer) }
        if let source = style.source(withIdentifier: sourceID) { style.removeSource(source) }
        guard let coverage, !coverage.lines.isEmpty else { return }

        let lines: [MLNShape] = coverage.lines.map { line in
            let coordinates = line.map(\.coordinate)
            return MLNPolyline(coordinates: coordinates, count: UInt(coordinates.count))
        }
        let source = MLNShapeSource(identifier: sourceID, shapes: lines, options: nil)
        let layer = MLNLineStyleLayer(identifier: layerID, source: source)
        layer.lineColor = NSExpression(forConstantValue: UIColor.systemTeal)
        layer.lineWidth = NSExpression(forConstantValue: 3)
        layer.lineDashPattern = NSExpression(forConstantValue: [2, 2])
        style.addSource(source)
        if let labelLayer = style.layers.first(where: { $0 is MLNSymbolStyleLayer }) {
            style.insertLayer(layer, below: labelLayer)
        } else {
            style.addLayer(layer)
        }
    }
}
