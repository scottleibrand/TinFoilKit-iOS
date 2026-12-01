import MapLibre
import UIKit

enum OfflineServiceIcons {
    struct Kind: Sendable {
        let id: String
        let title: String
        let aliases: [String]
        let minimumZoom: Int
        fileprivate let symbol: String
        fileprivate let color: UInt32

        fileprivate init(_ name: String, title: String, aliases: [String], minimumZoom: Int,
                         symbol: String, color: UInt32) {
            id = "tfk-service-" + name
            self.title = title
            self.aliases = aliases
            self.minimumZoom = minimumZoom
            self.symbol = symbol
            self.color = color
        }
    }

    static let kinds: [Kind] = [
        Kind("medical", title: "Medical care", aliases: ["hospital", "clinic", "doctors"], minimumZoom: 13,
             symbol: "cross.fill", color: 0x285478),
        Kind("pharmacy", title: "Pharmacy", aliases: ["pharmacy"], minimumZoom: 14,
             symbol: "pills.fill", color: 0x285478),
        Kind("police", title: "Police", aliases: ["police"], minimumZoom: 14,
             symbol: "shield.fill", color: 0x34436D),
        Kind("fire", title: "Fire station", aliases: ["fire_station"], minimumZoom: 14,
             symbol: "flame.fill", color: 0x983D20),
        Kind("fuel", title: "Fuel station", aliases: ["fuel"], minimumZoom: 14,
             symbol: "fuelpump.fill", color: 0x694913),
        Kind("charging", title: "EV charging", aliases: ["charging_station"], minimumZoom: 15,
             symbol: "bolt.fill", color: 0x694913),
        Kind("groceries", title: "Groceries", aliases: ["grocery", "supermarket"], minimumZoom: 15,
             symbol: "basket.fill", color: 0x356045),
        Kind("water", title: "Drinking water", aliases: ["drinking_water"], minimumZoom: 15,
             symbol: "drop.fill", color: 0x225B75),
        Kind("shelter", title: "Mapped shelter", aliases: ["shelter"], minimumZoom: 15,
             symbol: "house.fill", color: 0x654775),
        Kind("restroom", title: "Public restroom", aliases: ["toilets"], minimumZoom: 15,
             symbol: "toilet.fill", color: 0x4D5360)
    ]

    private static let pointSize = CGSize(width: 24, height: 24)
    private static let images = Dictionary(uniqueKeysWithValues: kinds.map { ($0.id, render($0)) })

    static func image(for kind: Kind) -> UIImage {
        images[kind.id] ?? render(kind)
    }

    static func install(in style: MLNStyle) {
        for kind in kinds {
            style.setImage(image(for: kind), forName: kind.id)
        }
    }

    private static func render(_ kind: Kind) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let bounds = CGRect(origin: .zero, size: pointSize)
        let image = UIGraphicsImageRenderer(size: pointSize, format: format).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()

            let background = UIColor(
                red: CGFloat((kind.color >> 16) & 255) / 255,
                green: CGFloat((kind.color >> 8) & 255) / 255,
                blue: CGFloat(kind.color & 255) / 255,
                alpha: 1
            )
            background.setFill()
            UIBezierPath(ovalIn: bounds.insetBy(dx: 2.5, dy: 2.5)).fill()

            let configuration = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
            guard let symbol = UIImage(systemName: kind.symbol, withConfiguration: configuration)
                ?? UIImage(systemName: "mappin.circle.fill", withConfiguration: configuration) else { return }
            let size = symbol.size
            let scale = min(14 / max(size.width, size.height), 1)
            let glyph = CGRect(x: bounds.midX - size.width * scale / 2,
                               y: bounds.midY - size.height * scale / 2,
                               width: size.width * scale, height: size.height * scale)
            symbol.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: glyph)
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}
