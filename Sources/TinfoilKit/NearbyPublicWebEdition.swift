import Foundation

/// Reviewed editions include their source credit and reuse notices in the exact pinned file.
struct NearbyPublicWebEdition: Sendable {
    let entry: NearbyPublicReference.Entry
    let publisher: String
    let source: URL
    let edition: String

    static let editions: [Self] = [
        Self(
            entry: .init(manifest: NearbyPublicManifest(
                id: "cdc-emergency-water-v1", byteCount: 2_983,
                sha256: "fa71ef7d695c28633539d5a0b10339b696992ae4d3e69aaf4f8374c32fb54d60"
            )!, title: "How to Make Water Safe in an Emergency"),
            publisher: "Centers for Disease Control and Prevention",
            source: URL(string: "https://www.cdc.gov/water-emergency/about/index.html")!,
            edition: "Source September 19, 2024 · reviewed December 1, 2026"
        ),
        Self(
            entry: .init(manifest: NearbyPublicManifest(
                id: "fda-power-outage-food-v1", byteCount: 3_341,
                sha256: "f4919ef3b5cfe1852b1e0a421a217e689eac0a7d51f0089136c8ce7557581786"
            )!, title: "Food Safety During Power Outages"),
            publisher: "U.S. Food and Drug Administration",
            source: URL(string: "https://www.fda.gov/food/buy-store-serve-safe-food/food-and-water-safety-during-power-outages-and-floods")!,
            edition: "Source reviewed December 1, 2026"
        )
    ]

    static let rights = "U.S. public-domain excerpt · MIT-licensed Tinfoil Kit notes"
}
