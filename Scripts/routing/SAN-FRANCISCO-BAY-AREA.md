# San Francisco Bay Area

The edition covers west −123.05, south 37.15, east −121.65, and north 38.35, including San Francisco, Oakland, San José, the Peninsula, central Marin, and Napa. One OpenStreetMap extract supplies the place index and routing graph across the Bay.

Download the archived December 1, 2026 Northern California extract and its MD5 sidecar. Verify the checksum before clipping with Osmium 1.16.0. [Geofabrik archive](https://download.geofabrik.de/north-america/us/california/norcal.html)

The input is 657,735,223 bytes. The publisher MD5 is `dffdab80cd19a2c1f19458a67447798c`, and the verified SHA-256 is `50f68a749271fe8351478779b82fd1aaa0126812b1b9db45a55bf05efd6e9a20`.

```sh
epoch=$(osmium fileinfo -g header.option.osmosis_replication_timestamp norcal-261201.osm.pbf)
osmium extract --strategy=smart --option types=multipolygon,restriction \
  --set-bounds --output-header "osmosis_replication_timestamp=$epoch" \
  --bbox=-123.05,37.15,-121.65,38.35 -o source.osm.pbf norcal-261201.osm.pbf
osmium check-refs source.osm.pbf
osmium tags-filter source.osm.pbf r/type=restriction -o restrictions.osm.pbf
osmium check-refs --check-relations restrictions.osm.pbf
```

The source replication timestamp is `2026-12-01T20:58:13Z`. The clip contains 25,725,569 nodes, 3,000,852 ways, and 51,039 relations. Osmium found zero missing way-node references and zero missing members across 18,357 turn restrictions. The exact clipped PBF is 199,407,768 bytes with SHA-256 `7953049fca967d0fe4a4a52e5377a1e70b31070bbfc557564fa43544132b990c`.

Extract zooms 6–15 from the pinned Protomaps v4 object. The basemap bounds are rounded outward to west −123.050001, south 37.149999, east −121.649999, and north 38.350001. The cutout has 17,968 entries covering 24,130 addressed tiles. It is 171,190,471 bytes with SHA-256 `73e46c18c197634e2ef8dc3557784ba07ba3bcc70fbb34cf1a5e1d56046e25fa`. Local tile checks cover the overview, San Francisco, Oakland, San José, San Rafael, Redwood City, Napa, Fremont, and all three sampled bridges. [Pinned basemap](https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7) · [Protomaps attribution](https://docs.protomaps.com/basemaps/downloads)

Build the installable edition with the [regional catalog bundle tool](README.md#regional-catalog-bundle) and Valhalla 3.9.2. Publish the exact clipped PBF and the notice with the installable files. The place, routing, and basemap data use ODbL 1.0 and credit OpenStreetMap contributors. The basemap also credits Protomaps. [OpenStreetMap license](https://www.openstreetmap.org/copyright)

Stage the manifest and its three app assets in `San Francisco Bay Area Regional Fixture` in the dedicated simulator app’s Documents folder. Run `MapTileTests/SanFranciscoBayAreaRegionTests` to exercise installation, local tiles, address and hospital search, walking the Golden Gate Bridge, driving the Bay Bridge, and driving through the Peninsula. Check actual sidewalk access and current bridge conditions separately from the dataset. [Golden Gate pedestrian access](https://www.goldengate.org/bridge/visiting-the-bridge/bikes-pedestrians/) · [Bay Bridge access](https://511.org/travel/bridges/san-francisco-oakland-bay-bridge)

## Edition files

The app downloads 683,604,929 bytes before temporary installation space. The manifest SHA-256 is `04abbb7cd9f19b91a337387e376f623e3ba890a26e1375a104641d88c82c6396`. The place index has 1,049,772 entries. The routing graph has 41 Valhalla tiles. [Data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-san-francisco-bay-area-2026-12-02)

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| Basemap | 171,190,471 | `73e46c18c197634e2ef8dc3557784ba07ba3bcc70fbb34cf1a5e1d56046e25fa` |
| Place index | 209,207,296 | `c17824728ee157ff527ebd019e8c47837ae3ff033ddd4dc18a5d2b957a360e9d` |
| Routing pack | 303,207,162 | `4b05b1d3f4bc654b0e924ac40160380affd865c85a1e5d5e40813bb18ae82c27` |

Valhalla reported 245 unparsed and five unsupported time-range conditions in the source. The regional producer’s default graph configuration omits graph timezone metadata.
