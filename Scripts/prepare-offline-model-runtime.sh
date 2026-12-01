#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=0.20.0
revision=95df4c2a932b4917ace66fcfef6c154e8d2a6699
source_sha256=1fe99ca0dba7ac035be1407a437359299312e7bddfb77e8b967bc27c28350d70
ios_sha256=ae6b2b2ea3e46964152110ad5bd64b754f39273add2eb4cc417bbbbd72c5e6e7
base="$PWD/.build/offline-model-runtime/$version"
package="$base/LiteRTLM"

if [[ -f "$package/.prepared" && "$(cat "$package/.prepared")" == "$source_sha256 $ios_sha256" ]]; then
    exit 0
fi

mkdir -p "$base"
staging=$(mktemp -d "$base/staging.XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT

fetch() {
    curl --fail --location --silent --show-error --retry 3 --connect-timeout 20 --max-time 360 \
        "$1" --output "$2"
}

sources=(LICENSE swift/Benchmark.swift swift/Config.swift swift/Conversation.swift
         swift/EmbeddingEngine.swift swift/EmbeddingEngineConfig.swift swift/Engine.swift
         swift/ExperimentalFlags.swift swift/LiteRTLMError.swift swift/Message.swift
         swift/ModelInfo.swift swift/ResponseFormat.swift swift/Tool.swift swift/ToolChoice.swift
         swift/ToolManager.swift)
mkdir -p "$staging/LiteRTLM/swift"
for file in "${sources[@]}"; do
    fetch "https://raw.githubusercontent.com/google-ai-edge/LiteRT-LM/$revision/$file" "$staging/LiteRTLM/$file"
done
source_digest=$(cd "$staging/LiteRTLM" && shasum -a 256 "${sources[@]}" | shasum -a 256 | cut -d ' ' -f 1)
if [[ "$source_digest" != "$source_sha256" ]]; then
    echo 'LiteRT-LM Swift sources failed SHA-256 verification.' >&2
    exit 1
fi

fetch "https://github.com/google-ai-edge/LiteRT-LM/releases/download/v$version/CLiteRTLM.xcframework.zip" \
    "$staging/ios.zip"
printf '%s  %s\n' "$ios_sha256" "$staging/ios.zip" | shasum -a 256 -c -
unzip -q "$staging/ios.zip" -d "$staging/LiteRTLM"

cat > "$staging/LiteRTLM/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LiteRTLM",
    platforms: [.iOS(.v15)],
    products: [.library(name: "LiteRTLM", targets: ["LiteRTLM"])],
    targets: [
        .binaryTarget(name: "CLiteRTLM", path: "CLiteRTLM.xcframework"),
        .target(name: "LiteRTLM", dependencies: ["CLiteRTLM"], path: "swift")
    ]
)
EOF

printf '%s %s\n' "$source_sha256" "$ios_sha256" > "$staging/LiteRTLM/.prepared"
python3 - "$staging/LiteRTLM" "$package" <<'PY'
import errno
import os
import sys
from pathlib import Path

source, destination = map(Path, sys.argv[1:])
try:
    os.rename(source, destination)
except OSError as error:
    if error.errno not in (errno.ENOTEMPTY, errno.EEXIST) or not (destination / '.prepared').is_file():
        raise
    if (source / '.prepared').read_bytes() != (destination / '.prepared').read_bytes():
        raise
PY
