#!/bin/bash
set -euo pipefail
target=aarch64-apple-ios
rev=b907d7887b8c71290970c94972ece1dc1d1bbe6a
rustup target add "$target"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 "https://codeload.github.com/jkcoxson/idevice/zip/$rev" -o "$work/src.zip"
unzip -q "$work/src.zip" -d "$work"
(
  cd "$work/idevice-$rev"
  CARGO_PROFILE_RELEASE_OPT_LEVEL=1 CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
    cargo build --locked --release --target "$target" -p idevice-ffi --no-default-features \
      --features ring,afc,installation_proxy,tunnel_tcp_stack,location_simulation,dvt,tcp,pair,usbmuxd,xpc
)
cp "$work/idevice-$rev/target/$target/release/libidevice_ffi.a" Vendor/idevice/
cp "$work/idevice-$rev/ffi/idevice.h" Vendor/idevice/
