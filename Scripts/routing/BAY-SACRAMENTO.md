# Bay Area–Sacramento corridor

The corridor extends the San Francisco Bay Area edition east through Vallejo, Fairfield, Vacaville and Davis to Sacramento. It covers west −123.05, south 37.15, east −121.15 and north 38.85. The smaller Bay Area edition remains available for trips within its coverage.

Build the place index and one Valhalla graph from the archived December 1, 2026 Northern California OpenStreetMap extract. Verify the publisher MD5 `dffdab80cd19a2c1f19458a67447798c` and SHA-256 `50f68a749271fe8351478779b82fd1aaa0126812b1b9db45a55bf05efd6e9a20` of the 657,735,223-byte input. The source replication timestamp is `2026-12-01T20:58:13Z`. [Geofabrik archive](https://download.geofabrik.de/north-america/us/california/norcal.html)

```sh
epoch=$(osmium fileinfo -g header.option.osmosis_replication_timestamp norcal-261201.osm.pbf)
osmium extract --strategy=smart --option types=multipolygon,restriction --set-bounds \
  --output-header "osmosis_replication_timestamp=$epoch" \
  --bbox=-123.05,37.15,-121.15,38.85 -o source.osm.pbf norcal-261201.osm.pbf
osmium check-refs source.osm.pbf
osmium tags-filter source.osm.pbf r/type=restriction -o restrictions.osm.pbf
osmium check-refs --check-relations restrictions.osm.pbf
```

The exact clip is 285,518,127 bytes with SHA-256 `f3103740695d9576ee098c18031007cee8d4f6abcd4360b501ee882516355dda`. It contains 37,521,392 nodes, 4,504,687 ways and 62,698 relations. Osmium found zero missing way-node references and zero missing members in the 25,214 turn restrictions.

Extract zooms 6–15 from the pinned Protomaps v4 object using PMTiles 1.31.2. The 255,000,568-byte basemap has SHA-256 `c5a67706dcfe318b598050620631b77764fd30f5e046eea1eecbdbf64de5c779` and 46,265 addressed tiles. Fourteen sampled tiles contained vector data, including the Bay Area, Carquinez Strait, Davis, Tower Bridge and the California State Capitol. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [Protomaps terms](https://docs.protomaps.com/basemaps/downloads)

Build and verify the edition with the [regional catalog bundle tool](README.md#regional-catalog-bundle), Osmium 1.16.0 and Valhalla 3.9.2. Publish the exact clipped source and attribution notice alongside the three app files. The data use ODbL 1.0 and credit OpenStreetMap contributors. The basemap also credits Protomaps. [OpenStreetMap copyright](https://www.openstreetmap.org/copyright)

Stage `manifest.json`, `basemap.pmtiles`, `places.sqlite` and `routing.tfkroute` in `Bay Area Sacramento Corridor Fixture` in the dedicated simulator app's Documents folder. Run `MapTileTests/BaySacramentoCorridorTests` to check catalog selection and offline use of the installed edition.

## Edition files

The app downloads 1,003,555,570 bytes before temporary installation space. The manifest SHA-256 is `a372d87c47de340278764816f929468454e46e30d80aa0102e994f2ce918de07`. The place index has 1,420,421 entries and the routing graph has 73 tiles. [Corridor release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-bay-sacramento-2026-12-02)

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Basemap | 255,000,568 | `c5a67706dcfe318b598050620631b77764fd30f5e046eea1eecbdbf64de5c779` |
| Place index | 288,276,480 | `6ab9f33e2e5f6f0344d453eb3a2d17e7afc844442d68b78db234d229ccbb0e8d` |
| Routing graph | 460,278,522 | `8024c495d506f10701eca38871d310e7c3dc4453799036a29a42177a6b810eb6` |

Valhalla reported 319 unparsed and 19 unsupported time-range conditions in the source. The default regional graph configuration omits timezone metadata.
