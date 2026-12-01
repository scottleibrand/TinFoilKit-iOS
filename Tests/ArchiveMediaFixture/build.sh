#!/bin/bash
# Generate an offline ZIM with seekable audio and video above the buffered reader limit.
set -euo pipefail
destination=${1:?Pass an output ZIM path}
compression=${2:-zstd}
case "$destination" in
    /*) ;;
    *) destination="$PWD/$destination" ;;
esac
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ffmpeg -hide_banner -loglevel error -f lavfi -i 'color=c=navy:s=160x96:r=10:d=4' \
    -an -map_metadata -1 -c:v libx264 -threads 1 -pix_fmt yuv420p -movflags +faststart "$work/large.mp4"
python3 - "$work" <<'PY'
from pathlib import Path
import struct
import sys

root = Path(sys.argv[1])
data_size = 34 * 1024 * 1024
rate = 48_000
sample_cycle = struct.pack("<32h", *(500 if i < 16 else -500 for i in range(32)))
with (root / "large.wav").open("wb") as wav:
    wav.write(struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + data_size, b"WAVE",
                         b"fmt ", 16, 1, 1, rate, 2 * rate, 2, 16, b"data", data_size))
    block = sample_cycle * (1024 * 1024 // len(sample_cycle))
    for _ in range(34):
        wav.write(block)

# Add a valid ISO base media free-space box after the H.264 stream.
with (root / "large.mp4").open("ab") as mp4:
    mp4.write(struct.pack(">I4s", 8 + data_size, b"free"))
    block = bytes(1024 * 1024)
    for _ in range(34):
        mp4.write(block)

(root / "index.html").write_text("""<!DOCTYPE html>
<html><head><title>Offline media fixture</title></head>
<body><h1>Offline media fixture</h1>
<audio id="archive-audio" controls preload="metadata" src="large.wav"></audio>
<video id="archive-video" controls playsinline preload="metadata" src="large.mp4"></video>
</body></html>
""", encoding="utf-8")
PY

cat > "$work/main.rs" <<'RS'
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args_os().skip(1);
    let folder = std::path::PathBuf::from(args.next().expect("media folder"));
    let output = args.next().expect("ZIM path");
    let compression = match args.next().and_then(|arg| arg.into_string().ok()).as_deref() {
        Some("zstd") => zimru::Compression::Zstd,
        Some("xz") => zimru::Compression::Xz,
        _ => return Err("Choose zstd or xz".into()),
    };
    let mut archive = zimru::writer::Creator::new();
    archive.set_main_path("index.html");
    archive.set_compression(compression);
    for (path, title, mime) in [
        ("index.html", "Offline media fixture", "text/html"),
        ("large.wav", "Offline audio fixture", "audio/wav"),
        ("large.mp4", "Offline video fixture", "video/mp4"),
    ] {
        archive.try_add_item(zimru::writer::Item::new(path, title, mime, std::fs::read(folder.join(path))?))?;
    }
    archive.write_to(output)?;
    Ok(())
}
RS
cargo build --manifest-path .build/zimru/Cargo.toml --locked --release --lib --target-dir .build/zimru-host
rustc --edition=2021 "$work/main.rs" --extern zimru=.build/zimru-host/release/libzimru.rlib \
    -L dependency=.build/zimru-host/release/deps -o "$work/bundle"
"$work/bundle" "$work" "$destination" "$compression"
