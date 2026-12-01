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
provider_answer=FCE1DA3B-4C65-44EA-A970-63B0E805D500

app_data() {
    xcrun simctl get_app_container "$simulator" "$app_id" data
}

support="$(app_data)/Library/Application Support"
digests=$(python3 - "$support" "$thread" "$provider_answer" <<'PY'
import base64
from hashlib import sha256
import json
from pathlib import Path
import sys

support, thread, provider_answer = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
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
source_url = "https://www.epa.gov/water-fixture?private_fixture=hidden#tab"
source_digest = sha256(source_url.encode()).hexdigest()
web = {"citation": {"url": source_url, "title": "Fixture publisher guidance",
                    "excerpt": "Provider-only citation text."},
       "text": "Independently captured fixture page."}
publisher = "https://www.epa.gov/fixture-answer"
online = {"id": provider_answer, "savedAt": date, "provider": "gpt",
          "question": "Stagingpetrel private question",
          "answer": f"The provider fixture mentions stagingpetrel [1](<{publisher}>).",
          "sources": [
              {"citation": {"url": publisher, "title": "Fixture provider handbook",
                            "excerpt": "Unshared provider response snippet."},
               "text": "Independently captured provider page."},
              {"citation": {"url": "https://www.fema.gov/fixture-unused", "title": "Uncited search hit"}}
          ]}
online_payload = json.dumps({
    "schemaVersion": 1, "kind": "onlineAnswer", "provider": "claude", "title": "Shared bronze tern answer",
    "date": date, "answer": "The bronzeternwater advice is available [1].",
    "citations": [{"number": 1, "title": "Received provider handbook", "origin": "www.epa.gov",
                   "excerpt": "Offline bronze tern publisher excerpt.", "url": publisher}]
}, separators=(",", ":")).encode()
online_digest = sha256(online_payload).hexdigest()
online_received = {"receivedAt": date, "payload": base64.b64encode(online_payload).decode()}
fixtures = [(support / "AskHistory" / f"{thread}.json", history),
            (support / "NearbySharedText" / f"{digest}.json", received),
            (support / "SavedOnlineAnswers" / "WebSources" / f"{source_digest}.json", web),
            (support / "SavedOnlineAnswers" / f"{provider_answer}.json", online),
            (support / "NearbySharedText" / f"{online_digest}.json", online_received)]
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
print(digest, source_digest, online_digest)
PY
)
read -r digest source_digest online_digest <<< "$digests"

cleanup() {
    local final_support
    final_support="$(app_data)/Library/Application Support" || return
    rm -f "$final_support/AskHistory/$thread.json" "$final_support/NearbySharedText/$digest.json" \
        "$final_support/SavedOnlineAnswers/WebSources/$source_digest.json" \
        "$final_support/SavedOnlineAnswers/$provider_answer.json" "$final_support/NearbySharedText/$online_digest.json"
}
trap cleanup EXIT

result_directory=$(mktemp -d "${TMPDIR:-/tmp}/tfk-nearby-shared-text.XXXXXX")
result="$result_directory/SharedText.xcresult"
TEST_RUNNER_TFK_NEARBY_TEXT_UI_FIXTURE=1 xcodebuild test -project TinfoilKit.xcodeproj -scheme TinfoilKit \
    -destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$derived_data" \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO -resultBundlePath "$result" \
    -only-testing:TinfoilKitUITests/NearbySharedTextUITests
xcrun xcresulttool get test-results summary --path "$result" --format json \
    | python3 -c 'import json, sys; result = json.load(sys.stdin); sys.exit(0 if result.get("passedTests") == 5 else "Expected five passing shared-text UI tests.")'
