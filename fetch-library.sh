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

# SideStore's local WireGuard responder, pinned to a verified release.
proxy_tmp=$(mktemp -d)
trap 'rm -rf "$proxy_tmp"' EXIT
curl --retry 3 -fsSL https://github.com/SideStore/em_proxy/releases/download/v0.9.3/EMProxy.xcframework.zip -o "$proxy_tmp/em.zip"
echo "3998789c38d09b55e488d46e31897affc7bbcb9c244d7a9d5b2d5cf6afd916c3  $proxy_tmp/em.zip" | shasum -a 256 -c -
unzip -q "$proxy_tmp/em.zip" 'EMProxy.xcframework/ios-arm64/*' -d "$proxy_tmp"
cp "$proxy_tmp/EMProxy.xcframework/ios-arm64/libem_proxy.a" Vendor/idevice/
cp -R "$proxy_tmp/EMProxy.xcframework/ios-arm64/Headers/EMProxy" Vendor/idevice/
