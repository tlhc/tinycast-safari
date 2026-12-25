#!/bin/bash
# Copy the extension protocol from a Tinycast checkout at the commit in TINYCAST_COMMIT.
# Usage: scripts/sync-protocol.sh <Tinycast checkout>
set -euo pipefail
checkout="$(cd "${1:?usage: $0 <Tinycast checkout>}" && pwd)"
cd "$(dirname "$0")/.."

wanted="$(cat TINYCAST_COMMIT)"
found="$(git -C "$checkout" rev-parse HEAD)"
if [[ "$found" != "$wanted" ]]; then
    echo "The checkout is at $found, not $wanted." >&2
    exit 1
fi

target=Sources/Safari/Protocol
mkdir -p "$target"
rm -f "$target"/*.swift
cp "$checkout"/Tinycast/Features/Extensions/Model/Protocol/*.generated.swift "$target/"
cp "$checkout/Sources/ProcessIO/PipeFraming.swift" "$target/"
