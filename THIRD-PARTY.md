# Third-party software, data and content

The iOS project's own code and documentation are [MIT](LICENSE). Third-party software and data retain their own licenses. Build scripts prepare dependencies under `.build/` and check the expected ETag for the Seattle map source. The app downloads content packs from their publishers or official mirrors when a user chooses them.

The full license texts that ship inside the app are collected during preparation:

- [Scripts/prepare-zim-reader.sh](Scripts/prepare-zim-reader.sh) writes the Rust crate and SwiftSoup notices to `.build/notices/`.
- [Scripts/prepare-map-assets.sh](Scripts/prepare-map-assets.sh) copies the MapLibre and Noto Sans licenses to `.build/map-assets/`.
- [Scripts/routing/prepare-apple-routing.sh](Scripts/routing/prepare-apple-routing.sh) writes the routing engine notices listed in [Scripts/routing/notice-sources.tsv](Scripts/routing/notice-sources.tsv).
- [Scripts/prepare-offline-model-runtime.sh](Scripts/prepare-offline-model-runtime.sh) verifies the pinned LiteRT-LM source and preserves the notices from Google's official iOS framework archive.
- The standard build embeds the LiteRT-LM framework with its upstream license and third-party notice bundle, plus [the app's LiteRT-LM source notice](Resources/LiteRTLM-Notices.txt).

## Linked into the app

| Component | Version | License |
| --- | --- | --- |
| [zimru](https://github.com/jasontitus/zimru), the ZIM reader | revision `cbafcb4` | MIT |
| [SwiftSoup](https://github.com/scinfu/SwiftSoup) | 2.14.4 | MIT |
| [MapLibre Native for iOS](https://github.com/maplibre/maplibre-native) | 6.29.0 | BSD-2-Clause |
| [Valhalla Mobile](https://github.com/Rallista/valhalla-mobile), the routing engine | 0.6.6 | MIT |
| [LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM/tree/v0.20.0), the optional local model runtime in the standard app | 0.20.0 | Apache-2.0, plus the framework's third-party notices |

Swift Package Manager verifies the pinned iOS LiteRT-LM XCFramework. The arm64 device and simulator slices each carry a license file and `third_party_licenses.bundle/oss_licenses.zip`. The notice bundle includes Eigen under MPL-2.0. The matching Eigen source and SHA-256 are in the app's bundled [LiteRT-LM notice](Resources/LiteRTLM-Notices.txt). The lightweight build omits LiteRT-LM. [SDK package manifest and binary checksum](https://github.com/google-ai-edge/LiteRT-LM/blob/v0.20.0/Package.swift) · [Eigen source pin](https://github.com/tensorflow/tensorflow/blob/faa06da43657488c1f7479289d11d15e03a15ba1/third_party/xla/third_party/eigen3/workspace.bzl) · [MPL-2.0](https://www.mozilla.org/MPL/2.0/)

zimru links these Rust crates, at the versions in [ReaderBridge/Cargo.lock](ReaderBridge/Cargo.lock):

| Crate | License |
| --- | --- |
| bitflags, crc, crc-catalog, errno, libc, md5, thiserror, zstd-rs | MIT or Apache-2.0 |
| chksum-hash-core, chksum-hash-sha2-256 | MIT |
| lzma-rust2 | Apache-2.0 |
| rustix | Apache-2.0 with LLVM exception, Apache-2.0, or MIT |

The large PDF reader enables the Apache-2.0 lzma-rust2 XZ decoder. Its pinned SHA-2 and support crates use MIT or Apache-2.0. The preparation script bundles each crate’s notices.

The large PDF reader also links the [zstd Rust binding](https://github.com/gyscos/zstd-rs), its zstd-safe wrapper, and zstd-sys with bundled libzstd. The binding and wrapper are BSD-3-Clause. zstd-sys supplies BSD-3-Clause and BSD-2-Clause notices, and libzstd uses its BSD license for this build. The preparation script collects the notices from the pinned packages. [Zstandard license](https://github.com/facebook/zstd/blob/dev/LICENSE)

cc, find-msvc-tools, jobserver, pkg-config, proc-macro2, quote, shlex, syn, thiserror-impl and unicode-ident (MIT or Apache-2.0, plus Unicode-3.0 for unicode-ident) run only while compiling.

Valhalla Mobile packages Valhalla and its dependencies. [Scripts/routing/README.md](Scripts/routing/README.md) records the exact revisions.

| Component | License |
| --- | --- |
| Valhalla | MIT |
| Boost | Boost Software License 1.0 |
| Protocol Buffers Lite | BSD-3-Clause; its UTF-8 range code is MIT |
| Abseil | Apache-2.0 |
| LZ4 and xxHash | BSD-2-Clause |
| RapidJSON | MIT, with the third-party terms in its license file |
| Howard Hinnant's date library, cpp-statsd-client, Flatbush, microtar, unordered_dense | MIT |
| protozero | BSD-2-Clause; code derived from Folly is Apache-2.0 |
| vtzero | BSD-2-Clause, with the external terms in its license files |
| IANA time zone database | Public domain |

## Bundled assets

- **App icon:** adapted from `mac/AppIcon.icns` in [Tinfoil Kit](https://github.com/tudor-city-ventures/tinfoil-kit) at revision `6417927`, © 2026 Tudor City Ventures, MIT. The notice is in [Sources/TinfoilKit/TinfoilKit-Icon-LICENSE.txt](Sources/TinfoilKit/TinfoilKit-Icon-LICENSE.txt).
- **Map font:** Noto Sans Regular glyphs from [protomaps/basemaps-assets](https://github.com/protomaps/basemaps-assets), © The Noto Project Authors, SIL Open Font License 1.1.
- **Seattle and Portland basemaps:** tiles from the [Protomaps v4 basemap on Source Cooperative](https://source.coop/protomaps/openstreetmap), which Protomaps distributes as an ODbL Produced Work. The basemaps include OpenStreetMap and Natural Earth data. Nearby can redistribute the exact basemap assets from the published Seattle and Portland regional editions with the same attribution. [Protomaps basemap terms](https://docs.protomaps.com/basemaps/downloads)
- **Seattle and Portland place indexes and routing packs:** derived from the exact BBBike OpenStreetMap extracts identified in the published manifests. Nearby relays these data files under ODbL 1.0. The app includes the release notices and keeps the original OpenStreetMap credit, edition, and data source with installed content. The source databases and machine-readable derivatives are available in the releases. [Seattle release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-seattle-2026-11-21) · [Portland release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-portland-2026-11-21) · [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/)
- **Seattle–Portland corridor:** the place index and routing data derive from matching Oregon and Washington OpenStreetMap extracts from Geofabrik, and preserve ODbL 1.0 and OpenStreetMap attribution. The release includes the exact merged and clipped source. The separate Protomaps v4 basemap retains its own edition and attribution. Nearby can relay all three exact files. Both app profiles include the original release notice. [Source and checksums](Scripts/routing/SEATTLE-PORTLAND.md) · [Corridor release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-seattle-portland-2026-11-29)
- **Seattle place index and routing graphs:** derived from OpenStreetMap data, © OpenStreetMap contributors, under the [Open Database License](https://www.openstreetmap.org/copyright). The legacy walking graph uses a [BBBike extract](https://download.bbbike.org/osm/bbbike/Seattle/). Optional `.tfkroute` bundles and imported regional place indexes retain the source data's terms. The app shows OpenStreetMap attribution on the map.

## Downloaded by the app

- **Gemma 4 E2B:** the optional 2,588,147,712-byte `gemma-4-E2B-it.litertlm` model is a direct download from the LiteRT Community's pinned edition on Hugging Face. The weights are Apache-2.0 and remain separate from the MIT app source. [Model edition](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/tree/6e5c4f1e395deb959c494953478fa5cec4b8008f) · [Gemma 4 license](https://gemma.ai/resources/apache-2/)
- **Weather Safety and Radio Directory:** U.S. National Weather Service radio listings from a dated public-domain snapshot. The independently written MIT notes link to NWS and CDC source pages. The downloadable ZIM preserves attribution, station coverage notes and original source links. Nearby relays the exact pinned edition. [Edition provenance](Scripts/weather-safety/README.md) · [NWS data terms](https://www.weather.gov/disclaimer)
- **Weather alerts and forecasts** come directly from NOAA’s National Weather Service. Updates retains publisher timestamps and forecast validity periods alongside the app’s last check. NWS content is generally public domain unless specifically marked otherwise. [NWS API](https://www.weather.gov/documentation/services-web-api) · [NWS data terms](https://www.weather.gov/disclaimer)
- **River observations and forecasts:** NOAA’s National Water Prediction Service provides the gauge directory and reported readings. Updates retains the station link, reported units and source timestamps. NWPS incorporates observations from contributing agencies and partners. [NWPS API](https://api.water.noaa.gov/about/api) · [NWPS partners](https://water.noaa.gov/meet-our-partners)
- **Map tiles:** the app's tile cache reads the same Protomaps v4 basemap, with the same OpenStreetMap attribution and license.
- **Content packs:** downloaded from Kiwix and its official mirrors when a user chooses them. Content Packs shows each archive’s attribution and links to license terms where available. In summary:
  - Wikipedia packs and Appropedia: CC BY-SA. Images carry their own licenses.
  - WikiMed Medical Encyclopedia: an English MDWiki archive downloaded directly from Kiwix. WikiProjectMed accepts CC BY-SA, CC BY and public-domain text. Media retain their individual terms. Archive sharing is disabled. [Content policy](https://www.mdwiki.org/wiki/Main_Page) · [License terms](https://www.mdwiki.org/wiki/WikiProjectMed:Copyrights) · [Edition metadata](https://download.kiwix.org/zim/other/mdwiki_en_all_maxi_2025-11.zim.meta4)
  - iFixit: CC BY-NC-SA 3.0, which prohibits commercial use.
  - ZIM Git collections of water, field medicine, post-disaster resources, food preparation and knots: the included documents retain their authors' individual terms. These are direct user downloads from Kiwix's open-access catalog. [Kiwix catalog FAQ](https://get.kiwix.org/en/solutions/catalog/)
  - Military medicine manuals: Kiwix archives the Federation of American Scientists' collection of published reference manuals. Individual documents retain their original terms. [Original collection](https://irp.fas.org/doddir/milmed/index.html) · [Kiwix download metadata](https://download.kiwix.org/zim/zimit/irp.fas.org_en_military-medicine_2026-10.zim.meta4)
  - Ready.gov Preparedness Guides: FEMA Ready.gov material archived by openZIM and distributed by Kiwix as an individual download. Content retains its source terms, including third-party documents published with scoped permissions. [Edition metadata](https://download.kiwix.org/zim/zimit/ready.gov_en_all_2026-10.zim.meta4) · [Example publisher terms](https://www.ready.gov/sites/default/files/2020-03/ready_emergency-financial-first-aid-toolkit.pdf)
  - The Stack Exchange Q&A packs contain public contributions under CC BY-SA 2.5, 3.0, or 4.0 as applicable to the revision. Individual third-party materials retain their terms. [Stack Exchange licensing](https://ham.stackexchange.com/help/licensing)
  - Wiktionary, Wikibooks, Wikivoyage, and Wikiversity text and media retain their applicable Wikimedia project and contributor terms. [Wikimedia licensing terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content)
  - LibreTexts textbooks retain each page’s license and attribution. [LibreTexts terms](https://www.libretexts.org/terms-conditions)
  - Energypedia articles use CC BY-SA 3.0. Attachments and credited third-party works can have different terms. [Energypedia terms](https://energypedia.info/wiki/Terms_of_use)
  - CD3WD collects manuals from many publishers. Documents carry their own notices, including limits on redistribution in some cases. [Example manual terms](https://www.cd3wdproject.org/new/INPHO/VLIBRARY/X0032E/X0032E00.HTM)
  - CDC Travelers’ Health and MedlinePlus are dated Kiwix downloads. U.S. government works generally enter the U.S. public domain. Credited third-party materials retain their terms. [CDC materials](https://www.cdc.gov/other/agencymaterials.html) · [MedlinePlus content terms](https://medlineplus.gov/about/using/usingcontent/)
  - Archive sharing is disabled for these collections.
- **Road closure advisories** use the Washington State Department of Transportation’s public Road Closures layer for low-volume, direct requests and local display. The app keeps the last successful snapshot on the device. Confirm redistribution terms before republishing or relaying this feed. [WSDOT closure layer](https://data.wsdot.wa.gov/arcgis/rest/services/TravelInformation/TravelInfoRoadAlerts/FeatureServer/2) · [Dataset terms](https://data.wsdot.wa.gov/arcgis/rest/services/TravelInformation/TravelInfoRoadAlerts/FeatureServer/info/iteminfo)
- **Printable references:** Household prints page ranges from installed packs. They include *Where There Is No Doctor* (Hesperian Health Guides) and Washington State Department of Health guidance, under their publishers' terms.

### Publisher book discovery

The app searches the official Kiwix OPDS catalog and reads per-edition Metalink metadata from Kiwix. The result carries publisher attribution, exact file size and SHA-256. The app can download a selected edition or verify a copy supplied through Files. Discovered editions are for local use and carry the terms of their original works. The app includes its own catalog and Metalink readers. [Kiwix catalog](https://library.kiwix.org/) · [Kiwix terms](https://get.kiwix.org/en/terms-conditions/)

The Spanish Wikipedia highlights edition `2026-10` can fall back from FAU to Wikimedia using the same publisher SHA-256. Kiwix lists both locations for the 217,314,941-byte edition. [Kiwix Metalink](https://download.kiwix.org/zim/wikipedia/wikipedia_es_top_mini_2026-10.zim.meta4)

The October 2026 French, German, Italian, and Portuguese Wikipedia selections and the Spanish full-text selection also pin publisher SHA-256 and exact sizes. Both the FAU and Kiwix mirrors returned the advertised sizes in byte-range checks. Individual media and text exceptions retain their terms. [Kiwix archive index](https://lb.download.kiwix.org/zim/wikipedia/) · [Wikimedia licensing terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content)

Twelve additional Wikipedia selections use Wikimedia as their primary host and the Kiwix mirror as a verified fallback. The app pins the hashes and exact file lengths from the Kiwix Metalinks. Text and media retain their own terms. Automatic archive sharing remains disabled for these editions. [Kiwix archive index](https://download.kiwix.org/zim/wikipedia/) · [Wikimedia licensing terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content)

## Build and test tools

These run on the developer's Mac and aren't shipped in the app.

| Tool | License |
| --- | --- |
| [go-pmtiles](https://github.com/protomaps/go-pmtiles) 1.31.2 | BSD-3-Clause |
| [@mapbox/vector-tile](https://github.com/mapbox/vector-tile-js) 2.0.4 and [pbf](https://github.com/mapbox/pbf) 4.0.1 | BSD-3-Clause |
| [pyosmium](https://github.com/osmcode/pyosmium) 4.2.0 | BSD-2-Clause |
| [pyvalhalla](https://pypi.org/project/pyvalhalla/) 3.9.3 | MIT |
| zimru's `zimwriterfs`, for the PDF test archive | MIT |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen) | MIT |

## Test fixtures

- `climate.zim`, downloaded from openzim's [zim-testing-suite](https://github.com/openzim/zim-testing-suite) at a pinned revision: Wikipedia content, CC BY-SA.
- [Tests/ZIMArchiveTests/Fixtures/pdf-collection.zim](Tests/ZIMArchiveTests/Fixtures/pdf-collection.zim), the OpenStreetMap XML under [Tests/RegionalPlaceIndexFixture](Tests/RegionalPlaceIndexFixture), and [Scripts/routing/fixture.osm](Scripts/routing/fixture.osm) are synthetic and part of this project under MIT. They don't describe real places.

### Nearby copies of saved text

Publisher excerpts and snapshots retain their respective rights and attribution. Private Nearby requires the sender to review the selected text and confirm permission to share it. Eligible GPT and Claude answer copies retain clickable links to the original cited sources. The sender can include excerpts from independently captured publisher text. Grounded Gemini results stay outside this workflow. [OpenAI web search citations](https://developers.openai.com/api/docs/guides/tools-web-search) · [Claude web search citations](https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool) · [Gemini grounding terms](https://aistudio.google.com/docs/terms#grounding-with-google-search)

The exact CDC emergency-water and FDA power-outage food editions include credited U.S. public-domain excerpts and separately labeled MIT-licensed Tinfoil Kit notes. Both files carry the source address, review date, reuse terms and nonendorsement notices. The household guest page retains those notices with each selected edition. [CDC reuse policy](https://www.cdc.gov/other/agencymaterials.html) · [FDA reuse policy](https://www.fda.gov/about-fda/about-website/website-policies)
