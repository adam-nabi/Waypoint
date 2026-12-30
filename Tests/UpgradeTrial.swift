import Foundation
import CryptoKit
import RCodesign
import ZIPFoundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let fixtureBundle = Bundle(url: root.appendingPathComponent("Payload/Locus.app"))!
let input = root.appendingPathComponent("input.ipa")
let key = root.appendingPathComponent("temp.p12")
let bytes = try Data(contentsOf: input)
let version = CommandLine.arguments[1]
let link = WaypointFeed.base + "/releases/download/v" + version + "/" + WaypointFeed.filename
let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
let release = WaypointFeed.Release(version: version, downloadURL: link, sha256: digest, size: bytes.count)
let changed = WaypointFeed.Release(version: version, downloadURL: link, sha256: String(repeating: "0", count: 64), size: bytes.count)
do {
    _ = try PersonalUpgrade.sign(input, release: changed, keyFile: key, password: "fixture")
    fatalError("Changed release accepted")
} catch let issue as UpgradeIssue { precondition(issue.message.contains("Download changed")) }
do {
    _ = try PersonalUpgrade.sign(input, release: release, keyFile: key, password: "wrong")
    fatalError("Invalid identity password accepted")
} catch let issue as UpgradeIssue { precondition(issue.message.contains("unlock")) }
print("Rejection checks passed")
let result = try PersonalUpgrade.sign(input, release: release, keyFile: key, password: "fixture")
let output = root.appendingPathComponent("result.ipa")
try result.write(to: output)
let directory = root.appendingPathComponent("inspection")
try FileManager.default.unzipItem(at: output, to: directory)
#if WAYPOINT_PERSONAL
let parts = [""]
#else
let parts = ["", "/PlugIns/WaypointTunnel.appex"]
#endif
for suffix in parts {
    let item = directory.appendingPathComponent("Payload/Locus.app" + suffix)
    precondition(Bundle(url: item)?.bundleIdentifier == fixtureBundle.bundleIdentifier! + (suffix.isEmpty ? "" : ".tunnel"))
    let entitlements = try RCodesign.entitlements(at: item)
    precondition(entitlements != nil)
    let cert = try Data(contentsOf: root.appendingPathComponent("cert.der"))
    let profile = try Data(contentsOf: item.appendingPathComponent("embedded.mobileprovision"))
    precondition(cert == profile)
}
print("Local signing and nested bundle checks passed")
