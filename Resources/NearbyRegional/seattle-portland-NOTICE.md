# Seattle–Portland corridor regional data

Edition 2026-11-29T21:21:19Z. © OpenStreetMap contributors.

The machine-readable place index (`places.sqlite`), Valhalla routing
pack (`routing.tfkroute`) and exact input extract (`source.osm.pbf`)
are available alongside this notice under the Open Database License 1.0.
The routing pack contains a Valhalla tile archive after its TFKROUTE header.

- Source publisher: <https://github.com/scottleibrand/TinFoilKit-iOS/releases/download/region-seattle-portland-2026-11-29/source.osm.pbf>
- Source extract SHA-256: `b30ac38849a7f4518c6dfb5b669ab6dacfec21853aaf9a9778187bb313cdf264`
- Copyright and attribution: <https://www.openstreetmap.org/copyright>
- ODbL 1.0 text: <https://opendatacommons.org/licenses/odbl/1-0/>

## Basemap

© OpenStreetMap contributors · Protomaps.

- Edition: Protomaps v4 440HxKhBAVMB.cR3WUFToSUubTpDm6b7
- Source: <https://data.source.coop/protomaps/openstreetmap/v4.pmtiles?versionId=440HxKhBAVMB.cR3WUFToSUubTpDm6b7>
- Terms (ODbL-1.0): <https://www.openstreetmap.org/copyright>

## Source extract provenance

Geofabrik GmbH produced the source state extracts from OpenStreetMap contributors’ data.
Both file headers carry OpenStreetMap replication timestamp `2026-11-29T21:21:19Z`.
State sequence numbers are local to each diff feed.

| Extract | Bytes | Publisher MD5 | SHA-256 |
| --- | ---: | --- | --- |
| [oregon-261129.osm.pbf](https://download.geofabrik.de/north-america/us/oregon/oregon-261129.osm.pbf) | 255,997,833 | [`8e68334379fb473178eedbfd4c8289fa`](https://download.geofabrik.de/north-america/us/oregon/oregon-261129.osm.pbf.md5) | `218ee7e92a4383b33f7d1d7ca9b67c64f1e56464557ad0df598c4ccd3a2d1119` |
| [washington-261129.osm.pbf](https://download.geofabrik.de/north-america/us/washington/washington-261129.osm.pbf) | 366,600,743 | [`7adfb8be7eacb2082f6671ff83283b39`](https://download.geofabrik.de/north-america/us/washington/washington-261129.osm.pbf.md5) | `9e628a27cd60924522cf8ebe9e6698fb15b686b73b19797424ec61649dbd93bc` |

The release includes the exact derived `source.osm.pbf`.
Osmium 1.16.0 merged the same-snapshot state objects once. The smart extract strategy used
bounding rectangle −123.22, 45.30, −121.90, 47.90 and retained complete ways and the
members of intersecting multipolygon and turn-restriction relations where present in the source.
The result passed `osmium check-refs` for way geometry. Its metadata confirms sorted objects,
a single version of each object, and no changeset records.
The filtered turn-restriction records contained 15,581 relations. The relation reference check
found zero missing nodes, ways, or relations.
[Geofabrik extraction process](https://download.geofabrik.de/technical.html) · [OSM data terms](https://www.openstreetmap.org/copyright)
