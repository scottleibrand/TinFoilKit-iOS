#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

if [[ $# != 2 ]]; then
    echo "Usage: $0 SIMULATOR_UDID DERIVED_DATA" >&2
    exit 2
fi
simulator=$1
derived_data=$2
app_id=org.tinfoilkit.ios
thread=FCE1DA3B-4C65-44EA-A970-63B0E805D100

app_data() {
    xcrun simctl get_app_container "$simulator" "$app_id" data
}

support="$(app_data)/Library/Application Support"
digest=$(python3 - "$support" "$thread" <<'PY'
import base64
from hashlib import sha256
import json
from pathlib import Path
import sys

support, thread = Path(sys.argv[1]), sys.argv[2]
date = 800_000_000
sources = [
    {"id": f"FCE1DA3B-4C65-44EA-A970-63B0E805D20{i}", "title": title,
     "origin": "Fixture library", "excerpt": "Unshared citation excerpt.",
     "location": {"archive": {"id": "FCE1DA3B-4C65-44EA-A970-63B0E805D301", "path": "Fixture"}}}
    for i, title in enumerate(["Unshared first citation", "Lighthouse handbook"])
]
history = {"schemaVersion": 1, "thread": {"id": thread, "updatedAt": date, "turns": [
    {"id": "FCE1DA3B-4C65-44EA-A970-63B0E805D101", "date": date, "question": "Unshared lighthouse question",
     "answer": "Reviewed lighthouse answer [2].", "quoteIndices": [], "sources": sources}
]}}
payload = json.dumps({"schemaVersion": 1, "kind": "ask", "title": "Shared cistern result", "date": date,
                      "answer": "The bronzecistern guidance is available [2].", "citations": [
                          {"number": 2, "title": "Shared handbook", "origin": "Fixture library",
                           "excerpt": "Offline cistern excerpt."}
                      ]}, separators=(",", ":")).encode()
digest = sha256(payload).hexdigest()
received = {"receivedAt": date, "payload": base64.b64encode(payload).decode()}
fixtures = [(support / "AskHistory" / f"{thread}.json", history),
            (support / "NearbySharedText" / f"{digest}.json", received)]
if any(path.exists() for path, _ in fixtures):
    raise SystemExit("A fixture already exists. Use a dedicated simulator with those fixture paths free.")
created = []
try:
    for path, data in fixtures:
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("x") as output:
            created.append(path)
            json.dump(data, output)
except OSError:
    for path in created:
        path.unlink(missing_ok=True)
    raise
print(digest)
PY
)

cleanup() {
    local final_support
    final_support="$(app_data)/Library/Application Support" || return
    rm -f "$final_support/AskHistory/$thread.json" "$final_support/NearbySharedText/$digest.json"
}
trap cleanup EXIT

TEST_RUNNER_TFK_NEARBY_TEXT_UI_FIXTURE=1 xcodebuild test -project TinfoilKit.xcodeproj -scheme TinfoilKit \
    -destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$derived_data" \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO \
    -only-testing:TinfoilKitUITests/LibraryAndMapsTests/testNearbyTextComposerPreviewsOnlySelectedFields \
    -only-testing:TinfoilKitUITests/LibraryAndMapsTests/testNearbyReceivedTextIsSearchableAndReopensSelectedCitation
