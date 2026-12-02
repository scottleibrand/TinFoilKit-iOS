mod chapters;

use std::collections::BTreeMap;
use std::fmt::Write;
use std::path::PathBuf;
use zimru::writer::{Creator, Item};
use zimru::Compression;

const TITLE: &str = "Weather Safety and Radio Directory";
const DATE: &str = "2026-12-02";
const NWS_TERMS: &str = "https://www.weather.gov/disclaimer";
const RADIO_DIRECTORY: &str = "https://www.weather.gov/dsb/counties";
const RADIO_DATA: &str = "https://www.weather.gov/source/nwr/JS/CCL.js";
const RADIO_ROWS: &str = include_str!("radio-2026-12.tsv");
const ILLUSTRATION: &[u8] =
    include_bytes!("../../Resources/NearbyPublic/offline-starter-illustration.png");
const LICENSE: &str = include_str!("../../LICENSE");

struct Area<'a> {
    id: &'a str,
    name: &'a str,
    stations: Vec<Station<'a>>,
}

struct Station<'a> {
    same: &'a str,
    site: &'a str,
    site_state: &'a str,
    frequency: &'a str,
    call: &'a str,
    coverage: &'a str,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let output = PathBuf::from(std::env::args_os().nth(1).ok_or("Missing destination")?);
    let mut archive = Creator::new();
    archive
        .set_uuid([
            0x2d, 0x1b, 0x3a, 0x6f, 0x93, 0x8d, 0x5e, 0xdc, 0x8a, 0x82, 0xfc, 0xdf, 0x26, 0x12,
            0x02, 0x00,
        ])
        .set_compression(Compression::Zstd)
        .set_compression_level(6);

    for (key, value) in [
        ("Title", TITLE),
        (
            "Description",
            "Weather safety guidance and county weather radio coverage",
        ),
        ("Language", "eng"),
        (
            "Creator",
            "Tinfoil Kit iOS contributors; U.S. National Weather Service",
        ),
        ("Publisher", "Tinfoil Kit"),
        ("Name", "tinfoilkit_weather_safety"),
        ("Date", DATE),
        ("License", "MIT; U.S. public-domain NWS data"),
        ("Source", RADIO_DIRECTORY),
    ] {
        archive.try_add_metadata(key, value.as_bytes())?;
    }
    archive.try_add_illustration(48, ILLUSTRATION)?;
    archive.try_set_main_path("index.html")?;
    add_book(&mut archive)?;
    add_radio_directory(&mut archive)?;
    archive.write_to(output)?;
    Ok(())
}

fn add_book(archive: &mut Creator) -> Result<(), Box<dyn std::error::Error>> {
    let mut contents = format!(
        "<p>Offline edition {DATE}. Prepare before severe weather and find transmitter frequencies and location codes when service is down.</p>\
         <p>Follow local instructions and current alerts during an emergency.</p>\
         <p><a href=\"radio-index.html\">Browse the weather radio directory by state or territory</a></p>\
         <h2>Weather safety</h2><ul>"
    );
    for chapter in chapters::CHAPTERS {
        let path = format!("{}.html", chapter.id);
        write!(contents, "<li>{}</li>", link(&path, chapter.title))?;
        let mut body = String::new();
        for (heading, paragraph) in chapter.sections {
            write!(
                body,
                "<h2>{}</h2><p>{}</p>",
                escape(heading),
                escape(paragraph)
            )?;
        }
        if chapter.id == "weather-radio" {
            body.push_str("<p><a href=\"radio-index.html\">Open the radio directory</a></p>");
        }
        body.push_str("<h2>Original agency sources</h2><ul>");
        for url in chapter.sources {
            write!(body, "<li>{}</li>", link(url, url))?;
        }
        write!(
            body,
            "</ul><p>Independent Tinfoil Kit summary. Sources reviewed {DATE}.</p>"
        )?;
        add_page(archive, &path, chapter.title, &body)?;
    }
    contents.push_str("</ul>");
    add_page(archive, "index.html", TITLE, &contents)?;

    let credits = format!(
        "<p>County-level transmitter and alert-code data came from the U.S. National Weather Service, captured {DATE}. \
         This independent edition formats selected source facts for offline use and does not indicate current service status.</p>\
         <ul><li>{}</li><li>{}</li><li>{}</li></ul>\
         <p>The original chapter wording, packaging and illustration are licensed under MIT.</p><pre>{}</pre>",
        link(RADIO_DIRECTORY, "NWS radio county coverage"),
        link(RADIO_DATA, "Exact upstream data URL"),
        link(NWS_TERMS, "NWS public-domain notice and reuse terms"),
        escape(LICENSE)
    );
    add_page(
        archive,
        "credits.html",
        "Weather Safety source and license notes",
        &credits,
    )?;
    Ok(())
}

fn add_radio_directory(archive: &mut Creator) -> Result<(), Box<dyn std::error::Error>> {
    let mut regions = BTreeMap::new();
    for row in RADIO_ROWS.lines().skip(1) {
        let parts: Vec<_> = row.split('\t').collect();
        let &[code, region, area, site, site_state, frequency, call, coverage, same] =
            parts.as_slice()
        else {
            return Err("Malformed radio row".into());
        };
        let id = same.get(1..).ok_or("Missing SAME area digits")?;
        let areas: &mut BTreeMap<&str, Area<'_>> = regions.entry((region, code)).or_default();
        let area_record = areas.entry(area).or_insert_with(|| Area {
            id,
            name: area,
            stations: Vec::new(),
        });
        if area_record.id != id {
            return Err(format!("Conflicting SAME area data for {area}, {region}").into());
        }
        area_record.stations.push(Station {
            same,
            site,
            site_state,
            frequency,
            call,
            coverage,
        });
    }

    let mut directory = String::from(
        "<p>Find the NWS-listed transmitter frequency and SAME alert location code for a county or other coverage area.</p>\
         <p><a href=\"weather-radio.html\">How to tune a weather radio and use a SAME code</a></p><ul>"
    );
    for ((region, code), areas) in regions {
        let state_path = format!("radio-{}.html", code.to_ascii_lowercase());
        write!(directory, "<li>{}</li>", link(&state_path, region))?;
        let title = format!("Weather radio coverage in {region}");
        let mut state_body = format!(
            "<p>{}</p><ul>",
            link("radio-index.html", "All states and territories")
        );
        for area in areas.values() {
            let area_path = format!("radio-{}-{}.html", code.to_ascii_lowercase(), area.id);
            write!(state_body, "<li>{}</li>", link(&area_path, area.name))?;
            add_radio_area(archive, region, code, &state_path, &area_path, area)?;
        }
        state_body.push_str("</ul>");
        add_page(archive, &state_path, &title, &state_body)?;
    }
    directory.push_str("</ul>");
    add_page(
        archive,
        "radio-index.html",
        "Weather radio coverage by state or territory",
        &directory,
    )?;
    Ok(())
}

fn add_radio_area(
    archive: &mut Creator,
    region: &str,
    code: &str,
    state_path: &str,
    area_path: &str,
    area: &Area<'_>,
) -> Result<(), Box<dyn std::error::Error>> {
    let title = format!("Weather radio for {}, {region}", area.name);
    let mut body = format!(
        "<p>County or coverage area <strong>{}</strong> · {}</p><ul>",
        escape(area.name),
        escape(region)
    );
    for station in &area.stations {
        let same = escape(station.same);
        if station.call.is_empty() {
            write!(
                body,
                "<li>SAME code {same}. The snapshot lists no transmitter for this entry.</li>"
            )?;
        } else {
            write!(
                body,
                "<li><strong>{} MHz · {}</strong> · {}, {}. SAME code {same}.",
                escape(station.frequency),
                escape(station.call),
                escape(station.site),
                escape(station.site_state)
            )?;
            if !station.coverage.is_empty() {
                write!(body, " NWS coverage note: {}.", escape(station.coverage))?;
            }
            body.push_str("</li>");
        }
    }
    let official = format!("https://www.weather.gov/dsb/county_coverage?State={code}");
    write!(
        body,
        "</ul><p>U.S. National Weather Service coverage snapshot {DATE}. Reception varies by location and transmitter status.</p>\
         <p>{} · {} · {}</p>",
        link(&official, "NWS coverage for this region"),
        link(RADIO_DATA, "NWS source data"),
        link(state_path, "Back to the region")
    )?;
    add_page(archive, area_path, &title, &body)?;
    Ok(())
}

fn add_page(archive: &mut Creator, path: &str, title: &str, body: &str) -> zimru::Result<()> {
    let title_html = escape(title);
    let page = format!(
        r#"<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title_html}</title></head><body><header><a href="index.html">Weather Safety and Radio Directory</a></header>
<main><h1>{title_html}</h1>{body}</main><footer><a href="credits.html">Source and license notes</a></footer></body></html>"#
    );
    archive.try_add_item(Item::new(path, title, "text/html", page.into_bytes()))
}

fn link(href: &str, title: &str) -> String {
    format!("<a href=\"{}\">{}</a>", escape(href), escape(title))
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}
