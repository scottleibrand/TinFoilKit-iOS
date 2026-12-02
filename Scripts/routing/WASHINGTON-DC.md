# Washington, DC area

The edition covers west −77.28, south 38.72, east −76.83, and north 39.07. It includes DC, Bethesda and College Park in Maryland, and Arlington and Alexandria in Virginia. Build one place index and routing graph from the same combined OpenStreetMap snapshot so trips can cross jurisdiction boundaries.

Use the archived November 30, 2026 extracts for DC, Maryland, and Virginia. Check each file against the publisher’s checksum and confirm that its PBF header has replication timestamp `2026-11-30T21:26:17Z`. [DC archive](https://download.geofabrik.de/north-america/us/district-of-columbia/) · [Maryland archive](https://download.geofabrik.de/north-america/us/maryland/) · [Virginia archive](https://download.geofabrik.de/north-america/us/virginia/)

| Input | Bytes | Publisher MD5 | Verified SHA-256 |
| --- | ---: | --- | --- |
| `district-of-columbia-261130.osm.pbf` | 21,127,906 | `a6ea96eb564889da2f51f8695fe8c4d8` | `f47a8e88d3298b8c62b1ebdbdf03d85bc4284d2381f28daff61cb606577d1484` |
| `maryland-261130.osm.pbf` | 217,670,171 | `43aed3329da99722001e20d89fde472c` | `d2f65edcb8bf293c1922442ea00dffdfbf08230cf2a3ec141caca06068c04cb2` |
| `virginia-261130.osm.pbf` | 430,191,980 | `49c9b9c59cff55826fe36ba6bea614f3` | `d9fe34e19f62234d3e906cc97ca14030917ae50f1725f04b21a965a1ec514ad7` |

Merge before clipping. This keeps roads and turn restrictions connected across the state and district lines. Osmium 1.16.0 runs as a standalone build tool.

```sh
osmium merge district-of-columbia-261130.osm.pbf maryland-261130.osm.pbf \
  virginia-261130.osm.pbf -o merged.osm.pbf
osmium extract --strategy=smart --option types=multipolygon,restriction \
  --set-bounds --output-header osmosis_replication_timestamp=2026-11-30T21:26:17Z \
  --bbox=-77.28,38.72,-76.83,39.07 -o source.osm.pbf merged.osm.pbf
osmium check-refs source.osm.pbf
osmium tags-filter source.osm.pbf r/type=restriction -o restrictions.osm.pbf
osmium check-refs --check-relations restrictions.osm.pbf
```

The clipped source has 7,965,739 nodes, 1,206,546 ways, and 12,676 relations. Osmium found zero missing way-node references and zero missing references across all 5,421 turn-restriction relations. The exact clipped PBF is 72,434,767 bytes with SHA-256 `bede5e5a8602dc5adde589671dcd0cb46a888c1183ae28800c0ca9b4662f9809`.

Extract basemap zooms 6–15 from the pinned Protomaps v4 object. The verified PMTiles cutout has 2,361 tiles and is 60,965,799 bytes. Its SHA-256 is `1fd925b06ea4f2ae11481d241bb867c00d3beba2c830e13d49eef09b6751f33b`. The overview and street tiles were opened locally at the Capitol, Arlington National Cemetery, Bethesda, Alexandria, and College Park. The basemap has a separate source snapshot dated March 31, 2026. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [Protomaps attribution](https://docs.protomaps.com/basemaps/downloads)

Build the installable edition with the [regional catalog bundle tool](README.md#regional-catalog-bundle) and Valhalla 3.9.2. Publish the exact clipped PBF and the notice with the installable assets. The place and routing data use ODbL 1.0 and credit OpenStreetMap contributors. The basemap retains its OpenStreetMap and Protomaps attribution. [OpenStreetMap license](https://www.openstreetmap.org/copyright)

Stage the release files in `Washington DC Regional Fixture` in the dedicated simulator app’s Documents folder. Run `MapTileTests/WashingtonDCRegionTests` to install the bundle, read local map tiles, search for places and a hospital, walk and drive across the Potomac in both directions, and drive from Maryland into the district.

For the Ask UI checks, import that bundle in Map on a dedicated simulator. Run `TinfoilKitUITests/LibraryAndMapsTests/testAskRoutesBetweenTwoInstalledPlaces` and `testAskShowsAnInstalledPlaceOnMap` with `TEST_RUNNER_TFK_TEST_ASK_WASHINGTON_REGION=1`.

The same fixture supports `testAskUsesValidatedModelRouteWithInstalledPlaces` and `testAskUsesValidatedModelServiceAtAnExplicitOrigin`. These UI tests supply a model response and exercise validation, place resolution, and routing inside the app. Test actual model interpretation on a supported iPhone using the same wording.

## Edition files

The app downloads 322,291,347 bytes before temporary installation space. The manifest SHA-256 is `5ed76a8e1b7710f7b3d9638022901d44aaa8ecb2b44bf2af155b1e85e2031d07`. The place index has 630,249 entries. The routing graph has 14 Valhalla tiles. [Data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-washington-dc-2026-11-30)

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Basemap | 60,965,799 | `1fd925b06ea4f2ae11481d241bb867c00d3beba2c830e13d49eef09b6751f33b` |
| Place index | 132,382,720 | `c8fa4098e3119ee2de725be8ad7320fc072ea15d01a1807d6a34f8487bb46cfb` |
| Routing pack | 128,942,828 | `dc8e906c9d7ba4967e56fb352fd20cb6ab7a61775ed52364c28e5bbb65cfbc90` |

Valhalla reported 99 unparsed time ranges and two unsupported time-range conditions in the source. This build uses the regional producer’s default graph configuration, which omits graph timezone metadata.
