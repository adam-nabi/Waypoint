#!/bin/bash
# Exercise the signing path entirely on the runner. Never install this fixture.
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/Trial"
cp "${1:-WaypointOne.ipa}" "$work/input.ipa"
cp Locus/Engine/Itinerary.swift "$work/Sources/Trial/"
sed -e '/^import SwiftUI/,$d' -e 's/Bundle.main/fixtureBundle/g' Locus/Engine/PersonalUpgrade.swift > "$work/Sources/Trial/Signer.swift"
echo '#endif' >> "$work/Sources/Trial/Signer.swift"
cp Tests/UpgradeTrial.swift "$work/Sources/Trial/main.swift"
cd "$work"
cat > Package.swift <<'PACKAGE'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "Trial", platforms: [.macOS(.v15)], dependencies: [
    .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.19"),
    .package(url: "https://github.com/xtool-org/swift-rcodesign.git", revision: "08650ab9d3bf95a0c585581b8bd63eb7b8315264")
], targets: [.executableTarget(name: "Trial", dependencies: [
    "ZIPFoundation", .product(name: "RCodesign", package: "swift-rcodesign")
], swiftSettings: [.define("WAYPOINT_INTEGRATED"), .swiftLanguageMode(.v5)])])
PACKAGE
if [[ "${1:-}" = Waypoint.ipa ]]; then
  sed -i '' 's/WAYPOINT_INTEGRATED/WAYPOINT_PERSONAL/g' Package.swift
fi
# Disposable, non-Apple identity. Nothing from the fixture is uploaded.
openssl req -new -newkey rsa:2048 -nodes -x509 -days 1 -subj '/CN=Test only' -keyout temp.key -out temp.crt
openssl x509 -in temp.crt -outform der -out cert.der
openssl pkcs12 -export -inkey temp.key -in temp.crt -out temp.p12 -passout pass:fixture -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
unzip -q input.ipa
app=Payload/Locus.app
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Info.plist")
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.0.1' "$app/Info.plist"
if [[ "${1:-}" = Waypoint.ipa ]]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.waypoint.gpsstudio.ABCDE12345' "$app/Info.plist"
fi
for item in "$app/PlugIns/WaypointTunnel.appex" "$app"; do
    if [[ ! -d "$item" ]]; then continue; fi
    python3 - "$item/embedded.mobileprovision" <<'PYTHON'
import datetime, pathlib, plistlib, sys
cert = pathlib.Path("cert.der").read_bytes()
data = plistlib.dumps(dict(DeveloperCertificates=[b"other",cert],ExpirationDate=datetime.datetime(2099,1,1)))
assert cert not in data
pathlib.Path(sys.argv[1]).write_bytes(data)
PYTHON
    openssl cms -sign -binary -nodetach -in "$item/embedded.mobileprovision" -signer temp.crt -inkey temp.key -nocerts -outform DER -out trial.cms
    mv trial.cms "$item/embedded.mobileprovision"
    cat > trial.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>get-task-allow</key><true/></dict></plist>
PLIST
    codesign -f -s - --entitlements trial.plist "$item"
done
swift run -Xswiftc -I -Xswiftc "$work/.build/artifacts/swift-rcodesign/RCodesignBinary/RCodesignBinary.artifactbundle/include" Trial "$version"
