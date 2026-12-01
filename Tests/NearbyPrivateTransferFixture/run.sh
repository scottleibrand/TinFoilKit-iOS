#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
output="$(mktemp -d)"
trap 'rm -rf "$output"' EXIT
xcrun swiftc -swift-version 6 -module-cache-path "$output/module-cache" -o "$output/verify" \
    Tests/NearbyPrivateTransferFixture/VerifyNearbyPrivateTransfer.swift \
    Sources/TinfoilKit/AnswerCitations.swift \
    Sources/TinfoilKit/Nearby{PrivateTransfer,PrivateTLS,PublicTLS,PublicManifest,ArchiveFiles,SharedText}.swift
"$output/verify" "$output"
