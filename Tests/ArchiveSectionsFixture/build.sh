#!/bin/bash
# Generate a ZIM for testing offline collapsibles and the reader’s script policy.
set -euo pipefail
destination=${1:?Pass an output ZIM path}
case "$destination" in
    /*) ;;
    *) destination="$PWD/$destination" ;;
esac
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/main.rs" <<'RS'
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let destination = std::env::args_os().nth(1).expect("ZIM path");
    let mut archive = zimru::writer::Creator::new();
    archive.set_main_path("index.html");
    archive.set_compression(zimru::Compression::None);
    let html = r##"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Offline sections fixture</title>
<style>
.mw-collapsible-content { display: block !important; }
.mw-collapsible tr { display: table-row !important; }
</style>
</head>
<body>
<h1>Offline sections fixture</h1>
<a id="jump-nested" href="#nested-target">Jump to nested details</a>
<div id="outer" class="mw-collapsible mw-collapsed">
  <h2>Parent section</h2>
  <div id="outer-body" class="mw-collapsible-content">
    <p>Details of the parent section.</p>
    <div id="nested" class="mw-collapsible mw-collapsed">
      <h3>Nested section</h3>
      <div id="nested-body" class="mw-collapsible-content">
        <p id="nested-target">Details of the nested section.</p>
      </div>
    </div>
  </div>
</div>
<div id="open-section" class="mw-collapsible">
  <h2>Initially expanded section</h2>
  <div id="open-body" class="mw-collapsible-content">Details of the initially expanded section.</div>
</div>
<table id="table-section" class="mw-collapsible mw-collapsed">
  <caption id="table-heading">Captioned table</caption>
  <tbody id="table-body">
    <tr><td>Details in the first row.</td></tr>
    <tr><td>Details in the second row.</td></tr>
  </tbody>
</table>
<table id="app-table" class="wikitable mw-collapsible mw-collapsed">
  <tbody>
    <tr id="app-table-heading"><td>Table with first-cell title</td></tr>
    <tr id="app-table-body"><td>Details of the first-cell table.</td></tr>
  </tbody>
</table>
<div id="app-section" class="hidden-begin mw-collapsible mw-collapsed">
  <div class="hidden-title">Appropedia section</div>
  <div class="hidden-content" id="app-body">Details of the Appropedia section.</div>
</div>
<div id="nav-section" class="NavFrame collapsed">
  <div class="NavHead">Navigation box</div>
  <div class="NavContent" id="nav-body">Links in the navigation box.</div>
</div>
<details id="native-section">
  <summary id="native-toggle">Native HTML section</summary>
  <p id="native-body">Details of the native section.</p>
</details>
<p id="script-sentinel">Unchanged</p>
<button id="inline-script" type="button" onclick="document.getElementById('script-sentinel').textContent = 'Inline script executed'">Archive script probe</button>
<script>document.getElementById('script-sentinel').textContent = 'Page script executed';</script>
</body>
</html>
"##;
    archive.try_add_item(zimru::writer::Item::new(
        "index.html", "Offline sections fixture", "text/html", html.as_bytes().to_vec(),
    ))?;
    archive.write_to(destination)?;
    Ok(())
}
RS
cargo build --manifest-path .build/zimru/Cargo.toml --locked --release --lib --target-dir .build/zimru-host
rustc --edition=2021 "$work/main.rs" --extern zimru=.build/zimru-host/release/libzimru.rlib \
    -L dependency=.build/zimru-host/release/deps -o "$work/bundle"
"$work/bundle" "$destination"
