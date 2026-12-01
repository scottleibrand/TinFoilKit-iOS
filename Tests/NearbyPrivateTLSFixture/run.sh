#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
output="$(mktemp -d)"
trap 'rm -rf "$output"' EXIT

xcrun swiftc -module-cache-path "$output/module-cache" -o "$output/verify" \
    Tests/NearbyPrivateTLSFixture/VerifyNearbyPrivateTLS.swift \
    Sources/TinfoilKit/Nearby{Public,Private}TLS.swift
"$output/verify"
