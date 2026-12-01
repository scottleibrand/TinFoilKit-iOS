# Seattle–Portland corridor

Build the address index and one Valhalla graph from the same OpenStreetMap snapshot. The edition covers west −123.22, south 45.30, east −121.90, and north 47.90. The corridor includes Seattle, Olympia, the Interstate 5 crossing, Vancouver and Portland.

Use the archived November 29, 2026 Oregon and Washington extracts. Match the publisher checksums and confirm both PBF headers report replication timestamp `2026-11-29T21:21:19Z`. The states have independent replication sequence numbers. [Oregon archive](https://download.geofabrik.de/north-america/us/oregon/) · [Washington archive](https://download.geofabrik.de/north-america/us/washington/) · [Geofabrik extract process](https://download.geofabrik.de/technical.html)

| Input | Bytes | Publisher MD5 | Verified SHA-256 |
| --- | ---: | --- | --- |
| `oregon-261129.osm.pbf` | 255,997,833 | `8e68334379fb473178eedbfd4c8289fa` | `218ee7e92a4383b33f7d1d7ca9b67c64f1e56464557ad0df598c4ccd3a2d1119` |
| `washington-261129.osm.pbf` | 366,600,743 | `7adfb8be7eacb2082f6671ff83283b39` | `9e628a27cd60924522cf8ebe9e6698fb15b686b73b19797424ec61649dbd93bc` |

Merge the states before clipping the corridor. This keeps shared OpenStreetMap objects and the data linking roads across the state line in one routing build. Use Osmium 1.16.0 and check that the extracted ways have all of their node references.

```sh
osmium merge oregon-261129.osm.pbf washington-261129.osm.pbf -o merged-states.osm.pbf
osmium extract --strategy=smart --option types=multipolygon,restriction \
  --set-bounds --output-header osmosis_replication_timestamp=2026-11-29T21:21:19Z \
  --bbox=-123.22,45.30,-121.90,47.90 -o source.osm.pbf merged-states.osm.pbf
osmium check-refs source.osm.pbf
```

Extract zooms 6–15 for the same rectangle from the pinned Protomaps v4 object. Run the [regional catalog bundle tool](README.md#regional-catalog-bundle) with the clipped PBF, its SHA-256, the verified PMTiles file, and the same bounds and edition timestamp. The place and routing data are ODbL 1.0 and must credit OpenStreetMap contributors. Preserve the Geofabrik source and keep the exact clipped PBF available alongside the derived data. The basemap retains its own OpenStreetMap and Protomaps attribution. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [OpenStreetMap license](https://www.openstreetmap.org/copyright)

The clipped source contains 32,747,115 nodes, 4,180,417 ways, and 34,045 relations. Osmium found zero missing way-node references. A separate check found zero missing references in the 15,581 turn-restriction relations. The source is 258,504,996 bytes with SHA-256 `b30ac38849a7f4518c6dfb5b669ab6dacfec21853aaf9a9778187bb313cdf264`. The verified basemap is 264,473,142 bytes with SHA-256 `bb7efbef9ee14cef7c9838e787b6e6f2787221d51a04a6927de30d201e36bf22`.

Before adding the catalog pin, verify the staged bundle and install it in an isolated simulator. Stage the complete bundle in `Seattle Portland Corridor Fixture` in the test app’s Documents directory. Run `MapTileTests/SeattlePortlandCorridorTests` to check place search in both states, offline driving between Seattle and Portland, and walking across the Interstate Bridge in both directions.

## Edition files

The catalog manifest SHA-256 is `e96a25e1f4d38c8dab6d1e6496dda902cdbd4419f2dca624fadafaa570e326aa`. The app downloads 1,156,269,356 bytes before temporary installation space. [Corridor release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-seattle-portland-2026-11-29)

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Basemap | 264,473,142 | `bb7efbef9ee14cef7c9838e787b6e6f2787221d51a04a6927de30d201e36bf22` |
| Place index | 447,430,656 | `084f979da90d2c730fbafa3def18154be396a40c52497288fcaebbeb78bbc975` |
| Routing graph | 444,365,558 | `c3767cff5292a8ef73e6b4a25746f93b4032722abd2b02eeafecbf1dad0438f2` |

The place index contains 1,939,761 entries, and the graph contains 257 tiles. Valhalla reported 270 unparsed conditional time ranges and 28 conditions using unsupported time-range features during compilation.
