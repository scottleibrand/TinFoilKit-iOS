# New York City area

The edition covers west −74.359, south 40.48, east −73.671, and north 40.96. It includes all five boroughs and nearby New Jersey. Build one place index and routing graph from the same OpenStreetMap snapshot so trips can cross the state line.

Download the archived December 1, 2026 extracts and their MD5 sidecars. Check each file against the sidecar and confirm the three PBF replication timestamps match. [New York](https://download.geofabrik.de/north-america/us/new-york.html) · [New Jersey](https://download.geofabrik.de/north-america/us/new-jersey.html) · [Connecticut](https://download.geofabrik.de/north-america/us/connecticut.html)

| Input | Bytes | Publisher MD5 | Verified SHA-256 |
| --- | ---: | --- | --- |
| `new-york-261201.osm.pbf` | 499,509,638 | `291fbaf46ea99afb6f51ef287e650cdc` | `cd32821cd2d840160d2e08e1bca0d41a5da919a13a8578ef3b26eb7b63af13e4` |
| `new-jersey-261201.osm.pbf` | 166,102,901 | `1fbc4ae6084b05e8a5fa9216b6e7fb9c` | `591792ca2ad61b333189d5cddff0045f7dbe876d6cfa5ad72cb5a4bb8cc0280e` |
| `connecticut-261201.osm.pbf` | 217,794,364 | `8b81be1f0abeee193fef48162752c52d` | `f0c42b186236339d735562e54cb169b6d0f7fe9e87579200efb386a33d6da839` |

Merge the three state extracts before clipping. Osmium 1.16.0 runs as a standalone build tool.

```sh
epoch=$(osmium fileinfo -g header.option.osmosis_replication_timestamp new-york-261201.osm.pbf)
osmium merge new-york-261201.osm.pbf new-jersey-261201.osm.pbf \
  connecticut-261201.osm.pbf -o merged.osm.pbf
osmium extract --strategy=smart --option types=multipolygon,restriction \
  --set-bounds --output-header "osmosis_replication_timestamp=$epoch" \
  --bbox=-74.359,40.48,-73.671,40.96 -o source.osm.pbf merged.osm.pbf
osmium check-refs source.osm.pbf
osmium tags-filter source.osm.pbf r/type=restriction -o restrictions.osm.pbf
osmium check-refs --check-relations restrictions.osm.pbf
```

The common replication timestamp is `2026-12-01T20:58:13Z`. The clipped source contains 15,104,524 nodes, 2,646,797 ways, and 33,553 relations. Osmium found zero missing way-node references and zero missing members across 13,662 turn restrictions. The exact clipped PBF is 140,150,542 bytes with SHA-256 `bedcc4e1a9cccfe7f9b0f56533337fb8307919305d1a36688b2fe680ef516170`.

Extract zooms 6–15 from the pinned Protomaps v4 object within bounds west −74.36, south 40.48, east −73.67, and north 40.96. The verified PMTiles cutout has 4,652 tile entries and is 113,019,784 bytes. Its SHA-256 is `493b49225c26039f4038ba52ac629d54aac6ee8e1a88a5c820f3493acac95edc`. The zoom 6 overview and zoom 15 tiles for all five boroughs and Fort Lee were opened from the local file. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [Protomaps attribution](https://docs.protomaps.com/basemaps/downloads)

Build with the [regional catalog bundle tool](README.md#regional-catalog-bundle) and Valhalla 3.9.2. Publish the exact clipped PBF and notice alongside the installable assets. The place, routing and map data use ODbL 1.0 and credit OpenStreetMap contributors. The basemap also credits Protomaps. [OpenStreetMap license](https://www.openstreetmap.org/copyright)

Stage the manifest and three app assets in `New York City Regional Fixture` in the dedicated simulator app’s Documents folder. Run `MapTileTests/NewYorkCityRegionTests` to install the bundle, read local tiles, search for places and a hospital, walk and drive across the George Washington Bridge in both directions, and walk across the Brooklyn Bridge.

## Edition files

The app downloads 626,886,261 bytes before temporary installation space. The manifest SHA-256 is `90844cae2d24d3981a5e47e86236128f03310c936ed21e88a911df69486ce5c1`. The place index has 1,269,143 entries. The routing graph has 29 Valhalla tiles. [Data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-new-york-city-2026-12-02)

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Basemap | 113,019,784 | `493b49225c26039f4038ba52ac629d54aac6ee8e1a88a5c820f3493acac95edc` |
| Place index | 253,595,648 | `67c1a5b6c2ca9fb5ce6a80a89404eeed7ef829b8e57ddb39a222bad9e9b90eb6` |
| Routing pack | 260,270,829 | `38eddda63cc40ebb983aa9000461a6e0d85f151c6fef57aba796baace22fdcea` |

Valhalla reported 100 unparsed and 20 unsupported time-range conditions in the source. The regional producer’s default graph configuration omits graph timezone metadata.
