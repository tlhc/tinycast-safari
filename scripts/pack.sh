#!/bin/bash
# Build the extension into build/<id>.tcext, and the release archive next to it.
set -euo pipefail
cd "$(dirname "$0")/.."

field() { /usr/bin/plutil -extract "$1" raw -o - extension.json; }
id="$(field id)"
bundle="build/$id.tcext"

swift build -c release
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Safari" "$bundle/Contents/MacOS/$id"
cp -R assets "$bundle/Contents/Resources/"
# The source manifest leaves out the protocol version, which the packed copy must have.
sed '1s/{/{\n  "api": "1.0",/' extension.json > "$bundle/Contents/Resources/extension.json"

# Debug symbols hold the paths of the machine that built them.
strip -rSTx "$bundle/Contents/MacOS/$id"
codesign --force --sign - --identifier "$id" "$bundle/Contents/MacOS/$id"
if grep -rqF "$HOME" "$bundle"; then
    echo "$bundle contains the path of your home folder." >&2
    exit 1
fi

archive="$id.tcext.zip"
rm -f "build/$archive"
(cd build && /usr/bin/zip -qrX "$archive" "$id.tcext" && shasum -a 256 "$archive" | tee "$archive.sha256")
