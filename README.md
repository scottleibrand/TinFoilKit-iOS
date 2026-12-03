# Tinfoil Kit for iOS

Tinfoil Kit puts a reference library, maps, and your household’s emergency notes on your iPhone. Download what you need while you’re connected, then look up a repair, check a map, or find your family’s meeting point when cell service is down or you’re traveling out of coverage.

[Build it from source](#build-locally) to set up a kit for the places you go and the people you plan with. Start with a few guides and a local map, then try them in airplane mode so you know what you’ll have when you need it.

This app is based on the original desktop Tinfoil Kit by Travis Bloom and Tudor City Ventures. [Desktop repository](https://github.com/tudor-city-ventures/tinfoil-kit) · [Official website](https://tinfoilkit.com/)

## Using the app

Open **Library → Offline readiness → Set up offline** to choose Essentials books, a regional map with search and directions, and the optional Gemma model on supported phones. Setup shows the download size, estimated storage needed for installation and indexing, and available storage. If the selection needs more space, setup shows how much to free before starting. New downloads use Wi‑Fi. You can resume an interrupted regional download from setup. After installation, **Run offline checks** verifies what works on the phone.

In setup, open **Wikipedia editions** to pick a different edition for each language. The app shows the size beside each choice and updates the download estimate as you choose. Essentials references, including Simple English Wikipedia, are optional when choosing editions yourself.

Download packs individually over Wi-Fi or choose **Download Essentials**, **Download Recommended**, or **Download all** to get packs in bulk for the selected languages. Content Packs offers Wikipedia selections in 11 languages, including Arabic, Chinese, Japanese, Korean, and Ukrainian. Select one of those five languages to include its editions in Essentials or Recommended. Essentials uses compact editions. Recommended uses full-text selections without images and includes repair guides where available. To allow cellular data for a transfer, open its download options and review the size. Download all includes WikiMed Medical Encyclopedia (about 2.3 GB) and both complete English Wikipedia editions. The text-only Wikipedia archive is about 53 GB, and the edition with images is about 127 GB. Indexing needs additional free space. [WikiMed manifest](https://download.kiwix.org/zim/other/mdwiki_en_all_maxi_2025-11.zim.meta4) · [Text-only Wikipedia manifest](https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_nopic_2026-06.zim.meta4) · [Illustrated Wikipedia manifest](https://download.kiwix.org/zim/wikipedia/wikipedia_en_all_maxi_2026-08.zim.meta4)

In **Content Packs → Extended library**, download practical Q&A and guides, English Wikimedia reference books, and seven LibreTexts textbook collections. The practical Q&A includes vehicle and bicycle repair, gardening, cooking, electronics, and sustainable living. Each English archive is available individually and counts toward **Download all** when English is selected. The CDC Travelers’ Health archive is dated November 2024, and MedlinePlus is dated January 2025. Use current publisher guidance when connected. [Archive editions and terms](CATALOG-AUDIT.md#desktop-extended-archives) · [Practical and reference editions](CATALOG-AUDIT.md#practical-and-reference-library-expansion)

Use **Search catalog packs** to find editions by title, topic, or language without internet. If you want more results, **Continue in Kiwix** copies the search into the publisher screen for review. **Search Kiwix** sends it when you tap the button.

Open **Downloads** to see bytes received, transfer speed, and estimated time remaining for active book, map, and model downloads. The estimate updates as data arrives and clears when a transfer stalls, pauses, or moves on to verification.

Pack downloads retry after temporary connection failures and publisher errors. A saved cellular transfer can be resumed from its own row, and the button indicates that cellular data is allowed. Bulk downloads use Wi-Fi. When the publisher supports resuming and iOS still has the partial file, the retry picks up where it left off. Otherwise it starts the file again. [Apple’s download resumption guide](https://developer.apple.com/documentation/foundation/pausing-and-resuming-downloads)

To install existing catalog editions offline, open **Library → Content Packs → Install offline kit from Files**. Select an exported kit folder or a folder containing the original ZIM files. In a desktop kit, select `downloads/library` for books. Review the books and regional maps found in the folder and choose what to install. The app verifies publisher checksums before each install. A stopped batch keeps the completed items and the originals. For a ZIM edition outside the catalog, use **Import from Files** in Library. [Desktop kit on another computer](https://github.com/tudor-city-ventures/tinfoil-kit/blob/64179271bcebffc5d76f1e3d13d2592e0089b6b1/GUIDE.md#on-another-computer)

To make a kit for another device, open **Library → Offline readiness → Set up offline → Export offline kit to Files**. Choose a preset or select the public books and published regional bundles you want to carry. Pick a folder to see the kit size, available space, and what remains to copy. If space is tight, you can fit the selection to the drive before exporting. Keep the storage connected until the app has checked the saved files. If the export is interrupted, choose the same folder and editions to continue. The finished folder includes a printable setup guide, `START-HERE.html`, and `INVENTORY.txt` with the editions and source details.

On the receiving device, choose the entire **Tinfoil Kit Offline Kit** folder in **Install offline kit from Files**. You can install in airplane mode if the files are already on the device or a connected drive. Use the separate household backup for private household information.

To copy directly from a desktop kit on the same Wi-Fi, open **Share with family** on the desktop. On iPhone, open **Library → Desktop kit**, scan the invitation QR code or paste its link, and connect. Select a book or the desktop basemap to copy it. The app checks the desktop’s key in the invitation, verifies book checksums and file sizes, and adds the results to Library or Map. With a desktop that supports verified byte ranges, a brief interruption to a large copy retries the unfinished range. To resume after closing the app, reconnect to the same desktop and select the file again. Saved ranges can be reused while the file is unchanged and iOS retains the cached copy.

After pairing, tap **Review household data** to preview and select desktop notes, Home, or pins to copy. The selected data is saved in Household for offline use. You can replace your notes, update Home, and add or update matching pins. Pins that exist only on your iPhone and your supplies stay in Household.

If the host allows family editing, **Edit desktop notes** lets you update the notes on that desktop kit. Unsent edits stay on this iPhone. In **Desktop kit**, tap **Resume notes draft** to reopen a draft before pairing. Pair with the same desktop kit and tap **Save** to send it. If the desktop notes changed, review the newer text before choosing which version to keep.

Under **Edit desktop places**, you can set or update Home and add, edit, or delete pins on the paired desktop. Unsent Home and pin edits stay on this iPhone. Open **Resume place draft** to keep editing, then pair with the same kit and tap **Save** when ready. The app checks the desktop place for changes immediately before writing. The desktop API cannot make the check and write atomic, so another edit in that interval can still be overwritten.

Tap **Find desktop kits** to see computers advertising a kit on the local network. Select a kit, then scan its pairing QR code or paste the link encoded in it. The app uses the advertised address and checks the key from the invitation before sharing the access code. Use **Use invitation address instead** to connect directly by link. [Desktop discovery protocol](https://github.com/tudor-city-ventures/tinfoil-kit/blob/84406b2e6ba089076e8793be1272469bea9d3cce/docs/DESIGN.md#sharing-and-home-servers)

To copy street tiles around a location, tap **Choose a smaller map area**. The selection must fit inside the desktop kit’s advertised detail coverage. Pan the Apple Maps preview or enter coordinates, choose a size, and tap **Copy this area**. Coordinate entry works without internet. The app copies the selected tiles over local Wi-Fi and makes the resulting offline basemap active in Map. Keep Tinfoil Kit open until the area finishes copying.

Press and hold an installed archive in Library to verify its checksum or remove it. Catalog packs use the publisher’s SHA-256 checksum. Other ZIM imports use the archive’s embedded checksum to check for corruption. Catalog packs also support repair and updates. Repair replaces a same-edition copy after checksum verification. An update keeps the earlier edition and its index available until the new one is verified and searchable.

Library and Ask can search article text and PDF pages as indexes build. Indexing resumes after an interruption when storage is available. Results from PDFs open to the matching page. Ask can stream a cited answer using an on-device model. With the model off or unavailable, Ask highlights short matching quotes and links to their saved sources. Choose **Include household notes in the on-device answer** to use your notes for one local answer.

Open **Library → Offline readiness → Library search storage** to see what the indexes use on disk. **Use titles only** reclaims an archive’s text index and keeps the archive available for reading. **Build full-text index** restores article and PDF text search and lets Ask quote those passages. The two complete English Wikipedia catalog packs start with title search when no index exists. Existing full-text indexes are kept.

Open **Ask options → Offline Chat** for a conversation with the model on your phone. It can use Apple Intelligence on iOS 26 or later. In the standard build on supported phones, **Ask options → Offline model** offers a 2.59 GB Gemma download for Ask and text chat. You can resume an interrupted download and use the model offline once it has been verified. In Ask, use **Answer model** when both Apple Intelligence and Gemma are available. The selected model handles the question and its answer. After it answers, you can try the other model with the same passages. Ask history shows which model produced each new answer. [Apple’s on-device models](https://developer.apple.com/foundation-models-framework/) · [Gemma model card](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm)

**Ask options → Ask history** reopens completed local cited answers and quotes, including links to the original installed article, PDF page, or cached web source. Saved excerpts remain available if their source is removed. Continue a conversation to bring its last question into local retrieval, or start a new one from Ask options. Conversations stay on the phone, and you can delete them from history.

On iOS 27 with a vision-capable Apple model, choose **Attach photo** in Offline Chat. Select a photo already on the phone when offline. The app prepares the image locally and passes it to the Apple model. Photos and messages stay in the conversation until you close it.

In an open article, use the archive back and forward buttons to retrace followed links, and **Find on page** to search the current article. In a PDF, use **Find in document** to jump between matches. Both reader searches work offline. Supported audio and video embedded in an installed archive can also play and seek offline, including media stored in XZ and Zstandard clusters.

Use **Show section** and **Hide section** on expandable Wikipedia and Appropedia sections and tables. A link to an anchor inside a folded section opens the section. The reader supplies these controls locally while archive scripts stay off.

Use **Add bookmark** in an article or PDF, then reopen it under **Library → Reading list**. The list also keeps recent reading and reopens PDFs on the page you were viewing. Clearing recent reading keeps your bookmarks.

When local evidence is insufficient, use **Ask online** to search Google or copy the question and open ChatGPT, Claude, or Gemini without an API key. These results open outside Tinfoil Kit. To ask inside Tinfoil Kit, add a provider’s API key under **Ask options → Online providers**. The app sends the question after you choose a provider and keeps API keys in the device’s Keychain. Future offline searches can use saved GPT or Claude answers, citation details, and readable source copies when available. Gemini grounding stays in the online session because Google restricts indexing and reuse of grounded responses and links. [Google grounding terms](https://ai.google.dev/gemini-api/terms#grounding-with-google-search)

Use **Queue for GPT** or **Queue for Claude** in Ask online to review and approve a question for later. A queued send starts when the app is in the foreground on an allowed connection. New requests default to unmetered data and wait for a provider API key. Open **Online providers** to see status, cancel a request, or read a saved answer and citations offline. A send whose outcome is uncertain requires your approval to retry, since the provider may already have processed it. The app saves the answer and citation details first. It saves readable copies of cited sources separately on an allowed connection.

After finding an article or PDF in your browser, copy its link and paste it into **Ask online → Save a web source**. You can also open **Saved web sources** from Ask options. Ask can cite readable text the publisher allows the app to save, and you can reopen or remove the source from that list. These copies stay on the device. Saved online answers remain available in their own results section. Offline Ask uses installed references and readable saved source copies for citations.

With a local model enabled, **Ask** searches installed books using your wording and related terms chosen on the phone. **Search** uses the words you enter and runs without a model. From its results, **Answer from these passages** can use the same evidence to write a cited answer.

Choose **Find newer publisher editions** on a catalog pack to check Kiwix for the same language and archive variant. A newer edition is available as an individual download after you review the publisher’s file details.

Use **Library → Content packs → Check installed books for updates** to see replacements already available in the app catalog. View them offline and review the size before approving a Wi-Fi download. **Check now** sends the archive series names of supported installed books to Kiwix and lets you review newer publisher editions. The working edition stays searchable until its replacement is ready.

Use **Library → Content packs → Find publisher books** to search Kiwix for more offline archives. This sends your typed search to Kiwix. Open a result and choose **Check publisher file** for the exact size and SHA-256. Choose **Download** for Wi-Fi or explicitly allow cellular in the download options. **Publisher downloads** in Content Packs shows approved transfers after relaunch, with pause, resume, and retry controls. The app installs the archive for offline reading and search after verification. You can also save the archive from Kiwix to Files and choose **Verify and import downloaded ZIM**.

Library packs, regional bundles, and the offline Gemma model can keep downloading while you switch tabs. Tap the download banner to see progress or pause a transfer. A pending regional bundle stays accessible from Downloads so you can resume it after pausing or reopening the app.

For questions about water service during a power outage, include your utility or service area. Ask looks for a saved reference that matches the area and quotes the passage if it gives an operating duration. The cited source shows which facilities and conditions the statement covers.

With Home set and regional place data installed, ask “Where’s the nearest pharmacy?” or “Find a hospital near home.” Ask shows the closest match in the installed data and its straight-line distance from Home. Ask “How do I get to the nearest hospital?” or “Directions to Meeting Place” to choose walking or driving directions from Home. You can name a saved pin, an exact place or street address in the installed index, or enter coordinates. For one mode, ask “Walk from Home to Meeting Place” or “Drive from Home to 325 9th Avenue, Seattle.” Map calculates the selected route locally when both endpoints have coverage. Use **Open in Google Maps** to pass destination coordinates to Google Maps. [Google Maps links](https://developers.google.com/maps/documentation/urls/get-started)

Ask can also use an explicit starting point. Try “Walk from Georgetown Waterfront Park to 1735 North Lynn Street” or “Drive from Meeting Place to the nearest hospital.” For a location without a route, try “Show Georgetown Waterfront Park on the map.” These lookups use saved places, coordinates, or installed place data and work with the on-device model turned off.

With an on-device model enabled, you can also ask “Can you plot a walking route from Georgetown Waterfront Park to 1735 North Lynn Street?” or “Which hospital is closest to 7117 Arlington Road?” Ask uses the model to interpret the request, then looks up places and routes in the installed data. Unrecognized requests continue through library search.

The Map tab saves tiles as you pan, zoom, or follow your location. Saved tiles stay in the app’s durable storage and remain available across launches. Basemap tiles use the Protomaps archive hosted by Source Cooperative. Library indexing continues while you use the Map tab. [Protomaps OpenStreetMap data](https://source.coop/protomaps/openstreetmap)

Open **Map → + → Map downloads** to limit automatic downloads to Wi-Fi or turn them off. The tile provider receives requests for the areas you view. You can check how much space saved tiles use or clear them. Clearing turns automatic downloads off and leaves bundled and imported maps available.

To save an area before a trip, frame it on Map and open **Map downloads → Save an offline area**. Choose the detail level and tap **Save visible area**. The save uses a non-cellular connection and remembers its selection and completed tiles if interrupted. Reopen **Map downloads** or tap the Downloads banner from any tab to pause or resume, including after relaunch. These tiles provide the basemap. Install a regional bundle for offline address search and directions.

Zoom in to see service symbols from saved tiles. **Map → + → Map symbols** shows the legend for medical care, pharmacies, police, fire stations, fuel, charging, groceries, drinking water, mapped shelters, and restrooms. Tap a symbol to open location actions and directions where offline routing is available. Shelter markers describe mapped structures. Look to local authorities for current emergency shelter status.

With regional place data installed, touch and hold a point on the map, then choose **Find services near here** and a service category. You can also use it from the actions for the map center or a selected place. Results are sorted by straight-line distance from that point. Tap a result to show it on the map.

Use **Map → + → Import map tiles** to add a regional PMTiles basemap from Files. Open **Installed basemaps** to switch maps or swipe to remove a standalone basemap. Tap **Show basemap coverage** to trace the active basemap’s stored tiles on the map. Large archives can show a lower overview zoom, indicated below the map. **Offline readiness** checks whether the active basemap has its most detailed tile at your saved Home.

Use **Map → + → Import regional bundle** and select a folder containing `manifest.json`, `places.sqlite`, and `routing.tfkroute`. A version 2 bundle also contains `basemap.pmtiles`. The app verifies and installs the files together and selects a basemap included in the bundle. Use **Installed regional bundles** to see the editions and sources or remove the bundle. You can still import a basemap separately for a version 1 bundle. [Regional bundle builder](Scripts/routing/README.md#regional-catalog-bundle)

Open **Map → + → Download regional bundle**. Bundles that cover the center of the map appear first. In offline setup, bundles that cover your saved Home appear first. Choose a region from the built-in catalog, or enter a publisher’s HTTPS manifest URL and its trusted SHA-256. Tap **Review download** to verify the manifest and see the edition, coverage, size, and terms. Tap **Download and install** to fetch the files. Tap **Done** to leave the download running or use the banner to pause or resume. Cellular data is off by default, and a pending job keeps the network setting chosen at review. Reopen **Download regional bundle** to discard a pending job. A publisher with a strong ETag and byte-range support can resume from the saved checkpoint. The app verifies all files before installing the bundle. [Portland data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-portland-2026-11-21) · [Seattle data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-seattle-2026-11-21)

The **Seattle–Portland corridor** bundle is about 1.16 GB. It includes a basemap, regional search, and one routing graph that connects the two cities across Washington and Oregon. [Corridor data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-seattle-portland-2026-11-29)

The **Washington, DC area** bundle is about 322 MB. It includes a basemap, regional search, and walking and driving directions across DC and the nearby parts of Maryland and Virginia. [Washington, DC data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-washington-dc-2026-11-30)

The **New York City area** bundle is about 627 MB. It includes all five boroughs and nearby New Jersey, with offline address and service search and walking and driving directions. [New York City data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-new-york-city-2026-12-02)

The **San Francisco Bay Area** bundle is about 684 MB. It includes a basemap, regional search, and walking and driving directions for San Francisco, the East Bay, the Peninsula, San José, central Marin, and Napa. [Bay Area data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-san-francisco-bay-area-2026-12-02)

The **Bay Area–Sacramento corridor** bundle is about 1 GB. Its basemap, place search, and connected routing graph extend the Bay Area edition through Vallejo, Fairfield, Vacaville and Davis to Sacramento and West Sacramento. [Corridor data and attribution](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-bay-sacramento-2026-12-02)

To move a published regional bundle between devices without downloading it again, open **Map → + → Installed regional bundles → Export bundle to Files** and choose a destination folder. The app saves a new edition folder with verified files and the original notice. On the other device, select that folder from **Map → + → Import regional bundle**. The destination needs space for a full copy.

In Map, press and hold a location to copy its coordinates, set it as home, or save a named pin. Map search accepts saved place names and coordinates such as `40.7128, -74.0060`, `40.7128 N 74.0060 W`, and `40°42′46″N 74°0′22″W`. The Household tab keeps notes, home, and pins on the device.

In **Household → Supplies and runway**, enter amounts on hand and your household’s daily use for water, food, fuel, electricity, and medication. The app estimates how many days each supply will last and shows the shortest known estimate. Leave unknown quantities or rates blank and update amounts as supplies change. Turn on **Include supply runway** in **Print the essentials** when you want the inventory on the household sheet.

In **Household → Import and export**, save a household backup to Files or restore one on another iPhone. The backup includes your supplies. The same screen imports and exports the desktop kit’s `notes.txt` and `places.json` files individually. If the local household file is damaged, restoring a backup or starting a new household keeps a separate copy of the damaged file.

In **Household → Share on local network**, select what guests can read. The public reference choices include the blank household check-in worksheet, neighborhood status log, Offline Starter chapters, guides from the installed Weather Safety and Radio Directory, and available verified CDC emergency-water and FDA power-outage food editions. Each reference is selected separately. Start the session on a trusted Wi-Fi or Ethernet network with IPv4. The share uses unencrypted HTTP, so someone who can watch local network traffic may read your selection.

Enter a name and create a one-time invitation for each device. The guest scans its QR code or opens its link on the same network and taps **Join household share**. The host can cancel an unused invitation, remove one joined device, or remove all devices. Removing one device leaves the others connected. The session ends after ten minutes, when you leave the screen, or when you stop it.

Guests can search the shared page, ask for cited quotes from the selected public references, and download shared locations as a GPX file. Each citation opens the quoted passage on the page. Publisher credit, edition, and reuse notices travel with the verified references. Quote searches stay in the guest’s browser. If you share Home and pins and enable directions, the phone can include walking and driving steps for up to three pins using installed routing data. Use **Allow guests to send notes** or **Allow guests to suggest pins** to receive one submission at a time. Review and accept or discard it on the host phone.

Under **Complete books**, select **Tinfoil Kit Offline Starter**, the installed **Weather Safety and Radio Directory**, or both. Guests can browse each book, read its source and license notes, and search its text. The Weather Safety book also supports county, transmitter, frequency, and SAME code searches. Book search runs on the host phone over the local connection.

With an on-device model available, the host can turn on **Answer guests with the offline model** for a share. **Send question** sends the guest’s question to the host phone over the local connection. The host can answer from the selected public passages and books. Citations open the passage or the exact page in its book. Tinfoil Kit keeps no question history for the share.

To let joined devices edit directly, select **Notes** or **Saved pins** and turn on **Let family edit shared notes and pins**. Guests can replace the shared notes and add, edit, or remove shared pins. Other household fields stay outside the editor. If another device saves first, the guest can copy their draft and reload the current version. Turn off editing at any time to keep the current shared information available for reading.

In **Updates**, choose a state or territory to save National Weather Service alerts with their issue and expiry times. Optionally enable **Use saved Home for forecasts** to send rounded Home coordinates to the National Weather Service and save daily and hourly forecasts. In Washington, opt in to WSDOT road closure advisories for the Puget Sound pilot. **Check for updates** fetches alerts first, then enabled closures, forecasts, and the selected river gauge. Reports stay available offline with their coverage and last successful check. [National Weather Service API](https://www.weather.gov/documentation/services-web-api) · [WSDOT Road Closures layer](https://data.wsdot.wa.gov/arcgis/rest/services/TravelInformation/TravelInfoRoadAlerts/FeatureServer/2)

Open **Updates → River gauge** and tap **Find gauges near saved Home**. NOAA receives a search area centered on rounded Home coordinates. Select a station to save its latest observation and available forecasts with their own timestamps and units. Later checks send only the station ID and follow the Updates metered-connection setting. [NOAA National Water Prediction Service](https://api.water.noaa.gov/about/api)

Open the WSDOT advisory button on an offline driving route to see possible matches for the same numbered highway and travel direction, along with other nearby reports. The saved lines give approximate locations. Check WSDOT for the exact closure before driving. [WSDOT statewide travel map](https://wsdot.com/Travel/Real-time/Map/)

Use Print the Essentials in Household for a printable copy of your household information and selected pages from installed references. Install a regional place index to include the nearest services to your saved home.

To build a regional address and service index, install `osmium==4.2.0` and run `python Scripts/build-regional-place-index.py region.osm.pbf region.sqlite --region "Region name" --source https://provider.example/region.osm.pbf`, using the actual source URL. Import the resulting SQLite file from Map. Address search and nearby services use all installed regional indexes, regardless of the active basemap. Open **Map → + → Installed place data** to review or remove an index and see its source and attribution.

Import compatible `.tfkroute` packs from Map, then tap **Directions** to choose **From**, **To**, and a travel mode. The starting point defaults to saved Home when available. Pick a saved pin, current position, an address from installed place data, or coordinates. You can swap the endpoints before calculating the route and tap individual steps to find them on the map. A routing pack must cover both endpoints. Open **Map → + → Installed routing packs** to check coverage or remove a pack. Build a graph from a regional OSM extract with `python Scripts/build-regional-routing-pack.py --help`. Routing packs are separate from basemap tiles and place indexes. [Routing engine and graph formats](Scripts/routing/README.md)

Use **Map → + → Distance units** to follow the system preference or choose metric or miles and feet. The choice applies to distance labels and newly calculated route steps, including spoken directions.

Use **Map → + → Directions language** to follow the system's preferred languages or pick a supported language for new route steps. Spoken steps use a matching iOS voice when available.

If your installed routing data does not cover a trip, **Download for this trip** lists catalog bundles whose coverage includes both endpoints. Pick a bundle to review its verified edition and size. After installation, Directions keeps both endpoints and the selected travel mode. The Portland area edition supports walking and driving across the Columbia River between Portland and Vancouver. [Portland area bundle](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-portland-2026-11-21)

When a route has turn instructions, tap **Start spoken directions** and go to the start of the route. Allow location access so the app can announce each step as you approach it, including while the screen is off. Tap **Stop spoken directions** or clear the route to stop location updates.

If you leave the route, spoken directions pause. Return to the route or tap **Update route from here** to calculate a new offline route to the same destination. An installed routing pack must cover both your current position and the destination.

To make a graph available for installation from the app bundle, place its `.tfkroute` file in `.build/routing-packs/` before running XcodeGen. Routing preparation creates this folder even when no graphs are bundled.

Open **Offline readiness** from the Library toolbar to check storage, installed content, indexing, model availability, and installed coverage at saved Home. Use **Run offline checks** to open a sample reference or PDF, retrieve and open a citation for a library topic, try an on-device sample answer, search installed place data, or calculate walking and driving routes. To test a disconnect on your phone, turn on Airplane Mode and turn Wi-Fi off before starting.

Open **Verify installed content** for a quick size check or a full checksum scan of installed books, regional bundles, and the downloaded model. The results flag missing or changed files and offer a verified Wi-Fi repair for eligible items. For a regional bundle, the app reuses healthy files and keeps the existing bundle in place until the replacement passes verification.

Open **Library → Find nearby** to see nearby devices. Enable **Sync public content** on both devices to automatically receive and relay the verified blank household check-in worksheet, neighborhood status log and Tinfoil Kit Offline Starter. The standard build supplies all three. The lightweight build can receive them for offline reading. The starter pack appears in Library after receipt and becomes searchable as it indexes. Nearby also relays the published Seattle, Portland, Seattle–Portland corridor, and Washington, DC area basemaps, place indexes and routing graphs. Each transfer checks available storage and resumes independently. Open **Map → +** to see the received data under **Installed basemaps**, **Installed place data**, or **Installed routing packs**. The place indexes support offline address and service search. The routing packs support offline walking and driving directions. Older versions of the app can exchange the worksheet. An active transfer can finish after you switch apps, and iOS may grant short background windows to sync with nearby peers. Enable Nearby notifications to get a prompt when a transfer needs more time. [Nearby sharing plan](DISASTER-SHARING.md) · [Apple background execution](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time)

Get **Weather Safety and Radio Directory** from **Library → Content packs** for local safety guides and U.S. weather band frequencies and county alert codes. A phone with the verified book can also pass it to nearby phones automatically when public sync is enabled. [Weather Safety edition and sources](Scripts/weather-safety/README.md)

Set **Keep free on this iPhone** in Nearby to reserve space before receiving or resuming public books and regional files. If a download would leave less than the selected amount after accounting for indexing or extraction, Nearby keeps its progress and tries again later.

Public sync also relays the reviewed CDC emergency-water and FDA power-outage food references. Open **Ask → Ask options → Saved web sources** to read the verified editions, their dates and publisher credit. You can search them offline. Removing a received edition pauses it until you choose **Allow again**. The standard build includes the initial copies. [CDC source](https://www.cdc.gov/water-emergency/about/index.html) · [FDA source](https://www.fda.gov/food/buy-store-serve-safe-food/food-and-water-safety-during-power-outages-and-floods)

To send an imported ZIM to someone nearby, open **Find nearby → Offer an imported archive**. Ask the other person to open **Receive a private archive**. Scan each other’s pairing codes on those screens, confirm you have permission to share the selected archive, then tap **Offer this archive**. The recipient sees the title and size and decides whether to accept. Keep both phones on the pairing screens so a brief interruption can resume. Leaving the screen ends the private session. After verification, the copy appears in Library and indexes for offline search.

To send a saved local Ask result, open **Ask → Ask options → Ask history**, open the conversation, and tap **Share this result nearby** on a result. Choose and edit the question, answer, citations, or excerpts you want to include, then preview the copy. You can also offer publisher text from **Saved web sources** or from an eligible GPT or Claude source saved from its publisher. Review the publisher credit and share only material you have permission to pass along. The other phone opens **Find nearby → Receive saved Ask content** for pairing and approval. Received copies are searchable offline in Ask and reopen under **Received from nearby**.

An eligible saved GPT or Claude answer also has **Share this answer nearby**. Review the answer, choose whether to include your question or saved publisher excerpts, and preview the copy with its original citations. On the receiving phone, open **Find nearby → Receive an online answer**. A received answer keeps links to the publishers and any included excerpts open offline.

Turn on **Notify me about interrupted downloads** in Nearby to get a rate-limited alert when a receive already underway stops in the background. Tap the alert to reopen Tinfoil Kit and let Nearby sync try again.

## Build locally

Use an Apple Silicon Mac with Xcode 26 or later, XcodeGen, Rust, Node.js, and Python 3. Build with Xcode 27 or later to enable Offline Chat photo input. Preparation downloads the reader, map, routing and model runtime dependencies plus a public ZIM test fixture. Gemma weights are downloaded separately from inside the app. Generated files and external data are stored in `.build/`.

```sh
rustup target add aarch64-apple-ios-sim
bash Scripts/prepare-map-assets.sh
bash Scripts/routing/prepare-apple-routing.sh
bash Scripts/prepare-offline-model-runtime.sh
bash Scripts/prepare-zim-reader.sh
xcodegen generate
xcodebuild build -project TinfoilKit.xcodeproj -scheme TinfoilKit \
    -destination 'platform=iOS Simulator,id=YOUR_SIMULATOR_UDID' \
    -derivedDataPath .build/AppDerivedData CODE_SIGNING_ALLOWED=NO
```

For a device build, add the Rust target `aarch64-apple-ios`, run `bash Scripts/prepare-zim-reader.sh device`, and select your development team and phone in Xcode.

To enable Seattle walking previews, download the Seattle PBF from BBBike, install `osmium==4.2.0` in a local Python environment, and run `python Scripts/build-walking-graph.py Seattle.osm.pbf .build/map-assets/seattle-walking.sqlite` before building. The walking graph and place database use OpenStreetMap data under ODbL 1.0. [BBBike Seattle extract](https://download.bbbike.org/osm/bbbike/Seattle/) · [OpenStreetMap attribution and license](https://www.openstreetmap.org/copyright)

### Lightweight release profile

The lightweight profile bundles the map engine, glyphs and notices. Install regional data separately. The offline disaster starter guide opens on first launch and remains available in Library. For a searchable edition with worksheets, open **Content packs** and choose **Install bundled copy** in the standard build. In the lightweight build, receive the pack through Nearby or download it from Content packs. The default development project can still bundle the Seattle map and test routing packs.

After preparing the device Rust reader and Apple routing engine, build and measure the lightweight profile locally.

```sh
bash Scripts/prepare-map-assets.sh --lightweight
xcodegen generate --spec project-lightweight.yml
xcodebuild build -project TinfoilKitLightweight.xcodeproj -scheme TinfoilKit \
    -configuration Release -destination generic/platform=iOS \
    -derivedDataPath .build/LightweightDeviceDerivedData CODE_SIGNING_ALLOWED=NO
python3 Scripts/check-lightweight-app.py \
    .build/LightweightDeviceDerivedData/Build/Products/Release-iphoneos/TinfoilKit.app
ditto -c -k --keepParent \
    .build/LightweightDeviceDerivedData/Build/Products/Release-iphoneos/TinfoilKit.app \
    .build/TinfoilKit-lightweight.zip
wc -c .build/TinfoilKit-lightweight.zip
```

The bundle check enforces a 62 MB ceiling before compression and flags bundled book archives, regional maps, place databases, routing graphs, and model weights. Run it on an archived lightweight app before uploading it too. Use App Store Connect device-specific size reports for the distribution download size. [Nearby disaster-sharing plan](DISASTER-SHARING.md)

## Test

On an Apple Silicon Mac with Xcode, prepare the Rust targets listed above and run the candidate checks on a dedicated simulator. The runner keeps app and archive test results in separate DerivedData directories and records the tested revision.

```sh
bash Scripts/verify-apple-candidate.sh "$TFK_SIMULATOR_UDID" .build/candidate-check
```

Use a new output directory for each run. Add `--ui-test TinfoilKitUITests/ClassName/testName` for each selected UI test after seeding its fixtures on that simulator. Add `--device "$TFK_IPHONE_ID" --team "$TFK_TEAM_ID"` for a signed build with the Mac’s existing signing configuration, and `--install` to install it after verification. Add `--lightweight` to build and measure the unsigned lightweight release. Keep run outputs local since build logs can include device and signing identifiers.

Run the `ZIMArchive` scheme on a dedicated simulator for library and search tests. For the `TinfoilKit` UI test scheme, install the debug app in a dedicated simulator and copy `.build/fixtures/climate.zim` into its Documents folder as `Climate Test.zim`. The test uses the Files picker to import it on a fresh install.

For offline web archive navigation, install **Ready.gov Preparedness Guides** individually from Content Packs on a dedicated simulator or iPhone. Run `MapTileTests/HouseholdPrintingTests/testInstalledReadyGovEditionOpensAndPrintsThePowerOutageGuide` with that simulator’s installed data. With Wi-Fi off in Airplane Mode on iPhone, cold-launch the app and open the home page, Power Outages, Earthquakes, and Be Informed. Open a paginated collection and follow a link that redirects to a different archived directory. Confirm relative links, anchors, back navigation, and bookmarks reopen the expected pages. In Household, preview both printed pages of the Power outages guide. [Ready.gov edition metadata](https://download.kiwix.org/zim/zimit/ready.gov_en_all_2026-10.zim.meta4)

For the nearby-service Ask UI test, build an index from `Tests/RegionalPlaceIndexFixture/places.osm` with `Scripts/build-regional-place-index.py`. Import it from Files using **Map → + → Import regional place data** on the dedicated simulator and set Home at latitude 47.610, longitude −122.330. The synthetic fixture should resolve to Central Hospital.

With that same index installed, run `TinfoilKitUITests/LibraryAndMapsTests/testMapFindsServicesAroundAnExplicitPoint` with `TEST_RUNNER_TFK_TEST_REGIONAL_PLACES=1`. The map center used in the test is closer to North Hospital, so it should appear first.

For the Ask-to-Map route UI test, install the synthetic routing graph built from `Scripts/routing/fixture.osm` and set Home at `47.50002, -122.0004`. The test asks for directions to the west endpoint, selects driving, and opens the resulting route steps.

For the regional bundle import UI test, copy a valid synthetic bundle folder named `Synthetic Regional Fixture` into the app’s Documents folder on the dedicated simulator. Set the dataset region to `Routing test fixture` when preparing the bundle. The test imports and removes that edition.

Build the two [archive media fixtures](Tests/ArchiveMediaFixture/build.sh) with `ffmpeg` installed and stage them in the dedicated simulator’s Documents as `large-offline-media-zstd.zim` and `large-offline-media-xz.zim`. Run `MapTileTests/ArchiveMediaPlaybackTests` and `MapTileTests/ArchiveReadRangeTests` to check the offline reader with real WAV and MP4 files over 32 MiB.

Build and stage `archive-collapsible-sections.zim` in the same Documents folder, then run `MapTileTests/ArchiveSectionsTests`. This checks table and block controls, navigation to a nested anchor, and disabled archive scripts in the production reader. Stage `wikipedia_en-simple_all_mini_2026-09.zim` to exercise a published article in the same suite. [Collapsible sections fixture](Tests/ArchiveSectionsFixture/build.sh)

Run `ZIMArchiveTests/ArchiveSearchModeTests` under the `ZIMArchive` scheme to check search modes, index removal and rebuilding, and edition replacement. On a dedicated standard-profile simulator, run `TinfoilKitUITests/SearchStorageUITests` with `TEST_RUNNER_TFK_TEST_SEARCH_STORAGE=1` to switch the bundled Offline Starter to titles only, open an article, relaunch, and restore full-text indexing.

Run `MapTileTests/OfflineServiceMapTests` on the dedicated simulator to check service icons and point selection with the bundled Seattle map, then reload using only saved local tiles.

To exercise interrupted HTTPS downloads, use a dedicated simulator that trusts a test certificate for `127.0.0.1`. Run `python3 Tests/RegionalDownloadFixture/serve.py BUNDLE CERTIFICATE KEY CONFIGURATION` with the synthetic bundle and its test server certificate and key. Copy the generated configuration into the app’s Documents folder as `RegionalHTTPSFixture.json` and run `MapTileTests/RegionalBundleTransferTests/testResumesInterruptedHTTPSDownload`. Restart the server before each run.

Run `python3 Tests/PackDownloadFixture/serve_slow.py CERTIFICATE KEY` with a certificate trusted on the dedicated simulator. Set `TEST_RUNNER_TFK_PACK_PROGRESS_FIXTURE_URL` to its printed HTTPS URL and run `TinfoilKitUITests/ActiveDownloadsUITests`. This uses a simulator-only Debug catalog and pauses the synthetic download from another tab.

To exercise pinned book updates, install an older edition with a replacement in the app catalog. Run `TinfoilKitUITests/LibraryAndMapsTests/testCatalogUpdateCanBeReviewedBeforeCheckingKiwix` with `TEST_RUNNER_TFK_TEST_CATALOG_UPDATE_EDITION_KEY` set to the replacement’s catalog ID and version joined by a hyphen. For a live check, use an installed edition with a newer Kiwix release beyond the app catalog and run `TinfoilKitUITests/LibraryAndMapsTests/testCheckInstalledBooksOpensFromContentPacks` with `TEST_RUNNER_TFK_TEST_INSTALLED_UPDATE_TITLE` set to the installed book’s title.

For the version 2 UI test, run `python Tests/RegionalBundleFixture/run.py --ui-bundle ".build/Synthetic Regional Map Fixture"` and copy that folder into the same simulator Documents folder. The test verifies automatic basemap selection, visible publisher credit, and removal.

For a portable export check, stage the full corridor edition as described in the corridor verification guide and run `MapTileTests/RegionalBundleExportTests`. On a dedicated simulator, copy the published Portland manifest and three app assets into `Portable Portland Fixture` inside Documents. Add a folder named `Portable Export Destination` with a `keep.txt` marker. Run `TinfoilKitUITests/LibraryAndMapsTests/testExportsPublishedRegionalBundleToFiles` with `TEST_RUNNER_TFK_TEST_REGIONAL_FILES_EXPORT=1` to exercise source and destination selection in Files. [Corridor test files](Scripts/routing/SEATTLE-PORTLAND.md) · [Portland release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-portland-2026-11-21)

For the installed verification UI check, import a disposable ZIM into a dedicated simulator as **Integrity archive fixture** and flip the final checksum byte in its installed copy. Run `TinfoilKitUITests/OfflineReadinessTests/testInstalledVerificationFindsSameSizeArchiveDamage` with `TEST_RUNNER_TFK_TEST_INSTALLED_INTEGRITY_FIXTURE=1`.

For the regional repair UI check, start a fresh regional HTTPS fixture and use the manifest it serves with the local fixture files to install the bundle from Files in a dedicated simulator. Change one byte at the end of its installed `places.sqlite` and leave the basemap and routing graph intact. Pass the server's JSON configuration as `TEST_RUNNER_TFK_TEST_REGIONAL_REPAIR_FIXTURE` and run `TinfoilKitUITests/OfflineReadinessTests/testRegionalRepairResumesAfterRelaunch`. The server log should show the interrupted and resumed place transfer.

For combined Files setup, run `MapTileTests/PortableKitExportTests` with the published Portland fixture above. Inside Documents, add the original Offline Starter ZIM under its release filename in `Portable Mixed Fixture` and a direct child folder called `Portland Bundle` with the same four Portland assets. Run `TinfoilKitUITests/LibraryAndMapsTests/testImportsAndExportsOfflineKitThroughFiles` with `TEST_RUNNER_TFK_TEST_PORTABLE_KIT_FILES=1` on a dedicated simulator where Portland is initially absent. [Pinned Offline Starter ZIM](Resources/NearbyPublic/tinfoil-kit-offline-starter_2026-11.zim)

For an automated run on a dedicated Mac simulator, add `--portable-files` to `Scripts/verify-apple-candidate.sh`. It stages the pinned Portland assets, runs the Files round trip, and removes its fixture folders. The pull request Mac workflow runs this check when portable export or its Files picker changes.

For the regional download recovery UI test, copy the same version 2 fixture into the test app’s `Library/Application Support/PendingRegionalDownload` directory on the simulator. Write `job.json` alongside the assets with `schemaVersion` set to `1`, `manifestSHA256` set to the SHA-256 of `manifest.json`, `cellular` set to `false`, and `started` set to `true`. The test reopens and installs the completed job without reaching a publisher.

For the named catalog download UI test, serve the version 2 fixture with a fresh `Tests/RegionalDownloadFixture/serve.py` process and a loopback certificate trusted by the dedicated simulator. Use a clean install with no pending download or installed copy of the synthetic bundle. Pass the generated JSON to the test runner as `TEST_RUNNER_TINFOILKIT_REGIONAL_CATALOG_FIXTURE="$(cat /path/to/RegionalHTTPSFixture.json)"` and run `TinfoilKitUITests/LibraryAndMapsTests/testNamedRegionalCatalogDownloadResumesAfterRelaunch`. The debug-only catalog entry reviews the verified manifest, then resumes and installs the bundle after the server drops the first asset transfer. After another cold launch with tile downloads disabled, the test looks up a street address and the nearest pharmacy, calculates walking and driving routes, and opens the route steps for each.

Run `TinfoilKitUITests/OfflineSetupUITests` on a dedicated Debug simulator to check the independent download choices. Point it to a fresh regional HTTPS fixture with the same environment variable to verify guided setup resumes the interrupted regional transfer after relaunch and opens its installed basemap. Pass `TEST_RUNNER_TFK_PACK_PROGRESS_FIXTURE_URL` as above to start Essentials in setup and pause it after dismissing setup.

Run `MapTileTests/NWPSRiverFeedTests` and `MapTileTests/NWPSRiverStoreTests` for river gauge lookup, timestamp parsing, and offline cache checks. For the saved river gauge UI test, stage a synthetic `selection.json` in the dedicated simulator’s `Library/Application Support/NWSAlerts/RiverGauge` cache and pass `TEST_RUNNER_TFK_TEST_NWPS_RIVER_FIXTURE=1`. Use gauge name `Synthetic River at Test Station`, a current check with an observed stage of 4.25 ft, and a future forecast stage of 5.5 ft.

For cross-tab regional controls, start a fresh regional HTTPS fixture with `--hold-first-transfer`, pass its JSON as `TEST_RUNNER_TFK_REGIONAL_GLOBAL_FIXTURE`, and run `TinfoilKitUITests/OfflineSetupUITests/testRegionalDownloadContinuesAcrossTabsAndResumesFromDownloads`. The test finds a bundled publisher passage with both Search and Ask while the fixture holds the place transfer open. It then pauses in Downloads and confirms the next request resumes from the saved byte offset.

Run `TinfoilKitUITests/RouteBundleOfferUITests` with a fresh regional HTTPS fixture and the same manifest environment variable. The test chooses two coordinates, opens the offered download, resumes after interruption, and checks the same route and its steps after installation.

To exercise desktop discovery, run a test desktop kit with **Share with family** enabled and a basemap in its copy catalog. Run `TinfoilKitUITests/DesktopDiscoveryUITests` with `TEST_RUNNER_TINFOILKIT_TEST_DESKTOP_DISCOVERY_NAME` set to the kit’s advertised name and `TEST_RUNNER_TINFOILKIT_TEST_DESKTOP_INVITATION` set to the link from its QR code. The simulator must be on the same local network. The test uses a stale address in both invitations, rejects the altered key, and opens the basemap catalog with the original key.

Run `MapTileTests/DesktopNotesDraftStoreTests` for local draft persistence. For `TinfoilKitUITests/LibraryAndMapsTests/testDesktopNotesDraftSurvivesRelaunchAndSavesAfterPairingAgain`, use an isolated desktop kit with synthetic notes and family editing enabled. Pass its invitation as `TEST_RUNNER_TINFOILKIT_TEST_DESKTOP_NOTES_INVITATION`. To check conflict recovery, pass `TEST_RUNNER_TFK_TEST_DESKTOP_NOTES_CONFLICT_TEXT` and replace the synthetic desktop notes with that value after the simulator saves its first local draft.

Run `MapTileTests/DesktopPlaceDraftStoreTests` for local Home and pin draft checks. Use the same isolated desktop kit with `TEST_RUNNER_TINFOILKIT_TEST_DESKTOP_PLACE_DRAFT_INVITATION` to run `TinfoilKitUITests/LibraryAndMapsTests/testDesktopPlaceDraftSurvivesRelaunchAndSavesAfterPairingAgain`.

Run `bash Tests/NearbyPublicFixture/run.sh` on a Mac with local networking access to exercise discovery, opt-in, relay, and completion of existing transfers after discovery stops. Run `bash Tests/NearbyPublicWebFixture/run.sh` to verify the exact CDC and FDA editions relay through an intermediate peer and respect the hide and allow controls. Run `bash Tests/NearbyPrivateTLSFixture/run.sh` and `bash Tests/NearbyPrivateTransferFixture/run.sh` to verify both certificate pins, recipient approval, interruption and resume, and private checkpoint cleanup. For the published regional receipt test, put the release’s `places.sqlite` and `routing.tfkroute` in `Nearby Portland Fixture` inside the dedicated simulator app’s Documents folder. Run `MapTileTests/NearbyRegionalCatalogTests/testPublishedPortlandReceiptsCanSearchRouteAndRelay`. [Portland release](https://github.com/scottleibrand/TinFoilKit-iOS/releases/tag/region-portland-2026-11-21)

Run `bash Tests/NearbyArchiveFixture/run.sh` for an interrupted and resumed 1 GiB transfer over the native Bonjour and TLS protocol. Run `MapTileTests/NearbyCorridorRelayTests` with the complete corridor bundle in `Seattle Portland Corridor Fixture` inside the dedicated simulator app’s Documents folder. This exercises the resume checkpoint, verifies the received basemap, place data and graph, and checks reoffering and cross-state directions from the received files. [Corridor test files](Scripts/routing/SEATTLE-PORTLAND.md)

Run `bash Tests/NearbySharedTextFixture/run.sh SIMULATOR_UDID DERIVED_DATA` with Tinfoil Kit installed on a dedicated simulator to check that unselected text stays out of the preview and that received citations reopen offline.

Project source code is under the [MIT license](LICENSE). See the [third-party notices](THIRD-PARTY.md) for dependency and content terms and the [implementation plan](PLAN.md) for milestones and release criteria.
