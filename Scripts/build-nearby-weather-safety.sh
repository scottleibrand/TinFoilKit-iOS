#!/usr/bin/env bash
# Rebuild the exact app catalog edition from the checked-in text and radio data.
set -euo pipefail

cd "$(dirname "$0")/.."
reader=${TFK_ZIMRU_CHECKOUT:-.build/zimru}
target=${TFK_ZIMRU_HOST_TARGET:-.build/zimru-host}
reader_revision=cbafcb41da64c390c7889b122c677f23bcde8dc5
destination=${1:-.build/nws-weather-safety_2026-12.zim}

if [[ "$(git -C "$reader" rev-parse HEAD)" != "$reader_revision" ]] ||
   ! git -C "$reader" diff --quiet HEAD; then
    echo "The pinned zimru writer checkout is required. Run Scripts/prepare-zim-reader.sh first." >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cargo build --manifest-path "$reader/Cargo.toml" --locked --release --lib --target-dir "$target"
rustc --edition=2021 Scripts/weather-safety/build.rs \
    --extern "zimru=$target/release/libzimru.rlib" \
    -L "dependency=$target/release/deps" -o "$work/build-weather-safety"
"$work/build-weather-safety" "$work/seed.zim"
mv "$work/seed.zim" "$destination"
