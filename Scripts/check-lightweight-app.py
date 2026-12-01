#!/usr/bin/env python3
"""Check the size and bundled content of an unpacked lightweight iOS app."""

import argparse
from pathlib import Path
import plistlib
import sys


MAX_BYTES = 62_000_000
DOWNLOAD_EXTENSIONS = {
    ".gguf", ".litertlm", ".mbtiles", ".pmtiles", ".sqlite", ".sqlite3", ".tfkroute", ".zim",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="built .app bundle")
    app = parser.parse_args().app

    try:
        with (app / "Info.plist").open("rb") as plist:
            info = plistlib.load(plist)
        if not isinstance(info, dict) or info.get("TFKLightweightProfile") is not True:
            raise ValueError("Expected a bundle built with the lightweight profile.")

        byte_count = 0
        included_data = []
        for path in app.rglob("*"):
            if path.is_symlink() or not path.is_file():
                continue
            byte_count += path.stat().st_size
            if path.suffix.lower() in DOWNLOAD_EXTENSIONS:
                included_data.append(path.relative_to(app).as_posix())
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        print(f"Could not check {app}: {error}", file=sys.stderr)
        return 1

    print(f"Lightweight bundle: {byte_count:,} bytes (limit {MAX_BYTES:,} bytes).")
    if byte_count > MAX_BYTES:
        print("The bundle exceeds the lightweight size limit.", file=sys.stderr)
    if included_data:
        print("Downloadable data files in the app bundle:", file=sys.stderr)
        for file in sorted(included_data):
            print(f"  {file}", file=sys.stderr)
    return 1 if byte_count > MAX_BYTES or included_data else 0


if __name__ == "__main__":
    sys.exit(main())
