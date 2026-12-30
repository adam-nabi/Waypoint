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
let credential = try UpdateIdentity(file: key, password: "fixture")
let encoded = try PropertyListEncoder().encode(credential)
let restored = try PropertyListDecoder().decode(UpdateIdentity.self, from: encoded)
try FileManager.default.removeItem(at: key)
let result = try PersonalUpgrade.sign(input, release: release, credential: restored)
print("Signing from restored identity without the source file passed")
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
    precondition(profile.range(of: cert) == nil)
    let original = try Data(contentsOf: root.appendingPathComponent("Payload/Locus.app" + suffix).appendingPathComponent("embedded.mobileprovision"))
    precondition(original == profile)
    try PersonalUpgrade.checkProfile(profile, certificate: cert, component: "app")
    do {
        try PersonalUpgrade.checkProfile(profile + cert, certificate: Data(cert.dropLast()), component: "app")
        fatalError("Unlisted certificate accepted")
    } catch let issue as UpgradeIssue { precondition(issue.message.contains("not listed")) }
    let expired = try PropertyListSerialization.data(fromPropertyList: ["DeveloperCertificates": [cert], "ExpirationDate": Date(timeIntervalSince1970: 0)] as [String: Any], format: .xml, options: 0)
    do {
        try PersonalUpgrade.checkProfile(expired, certificate: cert, component: "app")
        fatalError("Expired profile accepted")
    } catch let issue as UpgradeIssue { precondition(issue.message.contains("expired")) }
}
print("Local signing and nested bundle checks passed")
