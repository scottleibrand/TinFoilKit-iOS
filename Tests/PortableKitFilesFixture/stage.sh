#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
exec python3 - "$repo" "$@" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import uuid


APP_ID = "org.tinfoilkit.ios"
MIXED = "Portable Mixed Fixture"
DESTINATION = "Portable Export Destination"
FOLDERS = (MIXED, DESTINATION)
MARKER = ".tinfoilkit-portable-fixture-owner"
STATE = "portable-files-fixture.json"
ASSETS = {"basemap": "basemap.pmtiles", "places": "places.sqlite", "routing": "routing.tfkroute"}


def device_id(value):
    if str(uuid.UUID(value)) != value.lower():
        raise ValueError("Use an explicit simulator UDID.")
    return value.upper()


def check_root(root, simulator):
    if (len(root.parents) < 4 or tuple(parent.name for parent in root.parents[:3])
            != ("Data", "Containers", "data") or root.name != "Application"
            or root.parents[3].name.upper() != simulator):
        raise ValueError("The app container must be on the specified simulator.")


def verified(file, asset):
    if file.is_symlink() or not file.is_file() or file.stat().st_size != asset["byteCount"]:
        return False
    sha256 = hashlib.sha256()
    with file.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            sha256.update(block)
    return sha256.hexdigest() == asset["sha256"]


def cache_assets(manifest, cache):
    for kind, filename in ASSETS.items():
        asset = manifest["assets"][kind]
        size = asset["byteCount"]
        if (asset["filename"] != filename or not isinstance(size, int) or size <= 0
                or re.fullmatch("[a-f0-9]{64}", asset["sha256"]) is None
                or asset["url"] != manifest["artifactBaseURL"] + filename):
            raise ValueError(f"Invalid Portland pin for {filename}.")

        file = cache / filename
        if file.exists() or file.is_symlink():
            if not verified(file, asset):
                raise ValueError(f"Cached {filename} does not match the Portland pin.")
            continue
        with tempfile.TemporaryDirectory(dir=cache, prefix=".portable-download-") as temporary:
            download = Path(temporary) / filename
            subprocess.run([
                "curl", "--proto", "=https", "--proto-redir", "=https",
                "--fail", "--location", "--silent", "--show-error", "--retry", "3",
                "--max-filesize", str(size), "--output", str(download), asset["url"],
            ], check=True)
            if not verified(download, asset):
                raise ValueError(f"Downloaded {filename} does not match the Portland pin.")
            # Publish the verified cache entry without replacing a concurrent download.
            try:
                os.link(download, file)
            except FileExistsError:
                if not verified(file, asset):
                    raise


def stage(repo, simulator, app, cache):
    manifest_path = repo / "Resources/NearbyRegional/portland-2026-11-21.json"
    if not app.is_dir() or app.suffix != ".app":
        raise ValueError("Pass the built TinfoilKit simulator app.")
    cache.mkdir(parents=True, exist_ok=True)
    state_file = cache / STATE
    if state_file.exists() or state_file.is_symlink():
        raise ValueError("This cache already owns a fixture. Clean it up before staging again.")
    cache_assets(json.loads(manifest_path.read_text()), cache)

    command = ["xcrun", "simctl", "get_app_container", simulator, APP_ID, "data"]
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        subprocess.run(["xcrun", "simctl", "install", simulator, str(app)], check=True)
        result = subprocess.run(command, capture_output=True, text=True, check=True)
    container = Path(result.stdout.strip()).resolve(strict=True)
    root = container.parent
    check_root(root, simulator)
    documents = container / "Documents"
    if documents.is_symlink():
        raise ValueError("The simulator Documents directory is a symlink.")
    documents.mkdir(exist_ok=True)
    for name in FOLDERS:
        target = documents / name
        if target.exists() or target.is_symlink():
            raise ValueError(f"Fixture already exists: {target}")

    token = str(uuid.uuid4())
    with tempfile.TemporaryDirectory(dir=cache, prefix=".portable-owner-") as temporary:
        ownership = Path(temporary) / STATE
        ownership.write_text(json.dumps({"simulator": simulator, "containers": str(root), "token": token}))
        os.link(ownership, state_file)
    created = []
    try:
        for name in FOLDERS:
            target = documents / name
            target.mkdir()
            created.append(target)
            (target / MARKER).write_text(token)
        mixed = documents / MIXED
        region = mixed / "Portland Bundle"
        region.mkdir()
        shutil.copyfile(manifest_path, region / "manifest.json")
        for filename in ASSETS.values():
            shutil.copyfile(cache / filename, region / filename)
        starter = repo / "Resources/NearbyPublic/tinfoil-kit-offline-starter_2026-11.zim"
        shutil.copyfile(starter, mixed / starter.name)
        (documents / DESTINATION / "keep.txt").write_text("Portable review fixture\n")
    except BaseException:
        for target in created:
            shutil.rmtree(target)
        state_file.unlink()
        raise


def cleanup(simulator, cache):
    state_file = cache / STATE
    if state_file.is_symlink() or not state_file.is_file():
        raise ValueError("No fixture ownership record exists in this cache.")
    state = json.loads(state_file.read_text())
    token = state["token"]
    if state["simulator"] != simulator or str(uuid.UUID(token)) != token:
        raise ValueError("The fixture ownership record does not match this simulator.")
    root = Path(state["containers"])
    check_root(root, simulator)
    if root.exists():
        if root.resolve(strict=True) != root:
            raise ValueError("The recorded simulator container root has changed.")
        # Xcode can relaunch the app in a copy of its data container.
        for container in root.iterdir():
            documents = container / "Documents"
            if container.is_symlink() or documents.is_symlink() or not documents.is_dir():
                continue
            for name in FOLDERS:
                target = documents / name
                marker = target / MARKER
                if (not target.is_symlink() and not marker.is_symlink() and marker.is_file()
                        and marker.stat().st_size == len(token) and marker.read_bytes() == token.encode()):
                    shutil.rmtree(target)
    state_file.unlink()


try:
    repo = Path(sys.argv[1])
    arguments = sys.argv[2:]
    if len(arguments) != 3:
        raise ValueError("Use SIMULATOR_UDID APP CACHE_DIRECTORY or --cleanup SIMULATOR_UDID CACHE_DIRECTORY.")
    cache = Path(arguments[2]).resolve()
    if arguments[0] == "--cleanup":
        cleanup(device_id(arguments[1]), cache)
    else:
        stage(repo, device_id(arguments[0]), Path(arguments[1]).resolve(), cache)
except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
    sys.exit(f"Portable Files fixture: {error}")
PY
