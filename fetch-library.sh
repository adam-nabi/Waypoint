#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
lib=Vendor/idevice/libidevice_ffi.a
checksum=05e6f58f082ee9f866a60763debe9b016e003005d424ac227b8d459686a2b575
if [ ! -f "$lib" ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl --retry 3 -fsSL https://codeload.github.com/ChrisMack32/Locus/zip/refs/tags/v1.0.3 -o "$tmp/source.zip"
  unzip -p "$tmp/source.zip" "Locus-1.0.3/$lib" > "$tmp/library.a"
  echo "$checksum  $tmp/library.a" | shasum -a 256 -c -
  mv "$tmp/library.a" "$lib"
fi
echo "$checksum  $lib" | shasum -a 256 -c -
