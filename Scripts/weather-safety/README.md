# Weather Safety and Radio Directory

This independent Tinfoil Kit book contains nine original safety chapters and a weather-band radio directory. The December 2, 2026 National Weather Service data contains 6,751 listings across 3,297 county or other coverage areas. It includes locations, frequencies, station identifiers, and Specific Area Message Encoding (SAME) codes. The archive links each chapter to the official sources behind it. Radio pages identify the dated snapshot and link to the official station coverage and source data. [NWS county directory](https://www.weather.gov/dsb/counties) · [NWS reuse terms](https://www.weather.gov/disclaimer)

Website scripts, logos, illustrations, and live station status are excluded. The archive contains one original MIT Tinfoil Kit illustration. Its original summaries and builder are MIT. The published NWS source facts follow the NWS public-domain terms. The published station directory is a snapshot. Test local reception and use current official guidance during emergencies.

## Build

Prepare the pinned reader with [prepare-zim-reader.sh](../prepare-zim-reader.sh). Then run the book generator from the repo.

```bash
bash Scripts/build-nearby-weather-safety.sh
wc -c .build/nws-weather-safety_2026-12.zim
shasum -a 256 .build/nws-weather-safety_2026-12.zim
```

The generated archive is 524,313 bytes with SHA-256 `e567d500a11a34729ee003790103e69ba4ea2fd8edde1340509a2b2a8e5569bc`. Two independent builds produced identical bytes. Its main page and state and county page links open in the native reader. The app's full-text index retrieves the King County record by `KHB60 053033` and the tsunami guide by `tsunami evacuation`.

## Data provenance

The build uses the checked-in UTF-8 [normalized data snapshot](radio-2026-12.tsv) with SHA-256 `2efff2f8f38123cb3b8d9e733e9e5252174ad85e00973c4665cc591e4954d4e3`. The nationwide NWS `CCL.js` file was fetched December 2, 2026 with SHA-256 `a5caf1faaeb1be48d3e4696c0098e30bacf42836bbc9c8cec7025e2211f02aaf`. The Python normalizer reads the named data columns from plain text and never evaluates JavaScript. The normalized snapshot keeps build inputs stable when NWS updates its live file. [NWS data URL](https://www.weather.gov/source/nwr/JS/CCL.js) · [Example publisher coverage page](https://www.weather.gov/dsb/county_coverage?State=WA)

To prepare a new edition, review the source facts, credits, and safety guidance. Fetch and hash the publisher file, then run `python3 Scripts/weather-safety/normalize-radio.py INPUT SHA256 OUTPUT`. Refresh the checked-in snapshot, edition dates and UUID, asset name, expected size and digest, and catalog URL together.

Publish the separate ZIM asset under the catalog's GitHub release tag `book-weather-safety-2026-12-02` before merging the catalog pin. Verify the public HTTPS download against the catalog digest and byte count. The app bundle contains the catalog pin and app code. The recipient verifies the archive downloaded from the release or received over Nearby before installing it.
