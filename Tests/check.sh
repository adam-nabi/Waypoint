#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
swiftc -frontend -parse $(find Locus -name '*.swift')
swiftc Locus/Engine/Itinerary.swift Locus/Engine/DeviceTunnel.swift Tests/main.swift -o "$temp/trips"
"$temp/trips"
sed '/^import /d; /    private func beginBackground()/,$d' Locus/Engine/SpoofSession.swift > "$temp/body"
echo 'import Foundation' > "$temp/Session.swift"
cat "$temp/body" >> "$temp/Session.swift"
echo '    private func beginBackground() {}
    private func endBackground() {}
    private func postDropNotification(_ message: String) {}' >> "$temp/Session.swift"
sed -n '/    private func offset(/,$p' Locus/Engine/SpoofSession.swift >> "$temp/Session.swift"
sed '/^import CoreLocation/d' Locus/Support/SavedPlace.swift > "$temp/SavedPlace.swift"
echo 'import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
enum GPXCodec {' > "$temp/GPX.swift"
sed -n '/    private final class Reader/,$p' Locus/Engine/RouteBuilder.swift >> "$temp/GPX.swift"
swiftc -swift-version 5 "$temp/GPX.swift" Locus/Engine/Itinerary.swift "$temp/Session.swift" "$temp/SavedPlace.swift" Tests/SessionHarness.swift -o "$temp/session"
"$temp/session"
swiftc Standalone/LocalPacket.swift Tests/LocalPacketTests.swift -o "$temp/packet"
"$temp/packet"

# Keep the install action independent of transient modal presentation.
trial=Locus/Engine/PersonalUpgrade.swift
grep -Fq '@AppStorage("waypoint.install.message")' "$trial"
grep -Fq 'Task { @MainActor in await perform(checking: false) }' "$trial"
grep -Fq 'LastInstallResult()' Locus/Features/Settings/SettingsView.swift
