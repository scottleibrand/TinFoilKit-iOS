# Seattle–Portland corridor

Build the address index and one Valhalla graph from the same OpenStreetMap snapshot. The edition covers west −123.22, south 45.30, east −121.90, and north 47.90. The corridor includes Seattle, Olympia, the Interstate 5 crossing, Vancouver and Portland.

Use the archived November 29, 2026 Oregon and Washington extracts. Match the publisher checksums and confirm both PBF headers report replication timestamp `2026-11-29T21:21:19Z`. The states have independent replication sequence numbers. [Oregon archive](https://download.geofabrik.de/north-america/us/oregon/) · [Washington archive](https://download.geofabrik.de/north-america/us/washington/) · [Geofabrik extract process](https://download.geofabrik.de/technical.html)

| Input | Bytes | Publisher MD5 |
| --- | ---: | --- |
| `oregon-261129.osm.pbf` | 255,997,833 | `8e68334379fb473178eedbfd4c8289fa` |
| `washington-261129.osm.pbf` | 366,600,743 | `7adfb8be7eacb2082f6671ff83283b39` |

Merge the states before clipping the corridor. This keeps shared OpenStreetMap objects and the data linking roads across the state line in one routing build. Use Osmium 1.16.0 and check that the extracted ways have all of their node references.

```sh
osmium merge oregon-261129.osm.pbf washington-261129.osm.pbf -o merged-states.osm.pbf
osmium extract --strategy=smart --option types=multipolygon,restriction \
  --set-bounds --output-header osmosis_replication_timestamp=2026-11-29T21:21:19Z \
  --bbox=-123.22,45.30,-121.90,47.90 -o source.osm.pbf merged-states.osm.pbf
osmium check-refs source.osm.pbf
```

Extract zooms 6–15 for the same rectangle from the pinned Protomaps v4 object. Run the [regional catalog bundle tool](README.md#regional-catalog-bundle) with the clipped PBF, its SHA-256, the verified PMTiles file, and the same bounds and edition timestamp. The place and routing data are ODbL 1.0 and must credit OpenStreetMap contributors. Preserve the Geofabrik source and keep the exact clipped PBF available alongside the derived data. The basemap retains its own OpenStreetMap and Protomaps attribution. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [OpenStreetMap license](https://www.openstreetmap.org/copyright)

Before adding the catalog pin, verify the staged bundle and install it in an isolated simulator. Stage the complete bundle in `Seattle Portland Corridor Fixture` in the test app’s Documents directory. Run `MapTileTests/SeattlePortlandCorridorTests` to check place search in both states, offline driving between Seattle and Portland, and walking across the Interstate Bridge in both directions.
