#if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
import Foundation
import Security
import RCodesign
import ZIPFoundation
import CryptoKit

struct UpgradeIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Only sign the verified Waypoint One release, with the installed app's exact
// profiles and entitlements. No account login or provisioning service here.
enum PersonalUpgrade {
    static func sign(_ package: URL, release: WaypointFeed.Release, keyFile: URL, password: String) throws -> Data {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let source = work.appendingPathComponent("source.ipa")
        let bundle = Bundle.main.bundleURL
        guard let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              release.valid, release.version.compare(current, options: .numeric) == .orderedDescending,
              let installedID = Bundle.main.bundleIdentifier,
              installedID == "app.waypoint.gpsstudio" || installedID.range(of: #"^app[.]waypoint[.]gpsstudio[.][A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            throw UpgradeIssue("This build needs a newer matching Waypoint release.")
        }
        let bytes = try Data(contentsOf: package)
        guard bytes.count == release.size,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == release.sha256
        else { throw UpgradeIssue("Download changed. Check for updates again.") }
        try bytes.write(to: source)
        let archive = try Archive(url: source, accessMode: .read)
        var total: UInt64 = 0
        var paths = Set<String>()
        for entry in archive {
            let path = entry.path
            guard entry.type != .symlink, path == "Payload/" || path.hasPrefix("Payload/Locus.app/"),
                  !path.contains("\\"), !path.split(separator: "/").contains(".."),
                  !path.split(separator: "/").contains("."), !path.contains("//"),
                  !path.contains("\0"), paths.insert(path.lowercased()).inserted,
                  paths.count <= 4096, entry.uncompressedSize <= 150_000_000 - total
            else { throw UpgradeIssue("Unexpected release contents.") }
            total += entry.uncompressedSize
        }
        try fm.unzipItem(at: source, to: work)
        let payload = work.appendingPathComponent("Payload")
        let app = payload.appendingPathComponent("Locus.app")
        var mapping = [String: Data]()
        #if WAYPOINT_INTEGRATED
        let plugins = try fm.contentsOfDirectory(atPath: app.appendingPathComponent("PlugIns").path)
        guard plugins == ["WaypointTunnel.appex"] else { throw UpgradeIssue("Unexpected plug-ins.") }
        let parts = ["", "PlugIns/WaypointTunnel.appex"]
        #else
        guard !fm.fileExists(atPath: app.appendingPathComponent("PlugIns").path) else { throw UpgradeIssue("Wrong build for this installation.") }
        let parts = [""]
        #endif
        let (certificate, identity) = try signingIdentity(keyFile, password)
        for part in parts {
            let old = part.isEmpty ? bundle : bundle.appendingPathComponent(part)
            let new = part.isEmpty ? app : app.appendingPathComponent(part)
            let profile = try Data(contentsOf: old.appendingPathComponent("embedded.mobileprovision"))
            let info = try Data(contentsOf: new.appendingPathComponent("Info.plist"))
            guard var plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == (part.isEmpty ? "app.waypoint.gpsstudio" : "app.waypoint.gpsstudio.tunnel"),
                  plist["CFBundleExecutable"] as? String == (part.isEmpty ? "Locus" : "WaypointTunnel"),
                  plist["CFBundleShortVersionString"] as? String == release.version,
                  profile.range(of: certificate) != nil,
                  let entitlements = try RCodesign.entitlements(at: old)
            else { throw UpgradeIssue("The identity, app or tunnel profile does not match.") }
            // Preserve the already provisioned identity, including the personal team suffix.
            let identifier = installedID + (part.isEmpty ? "" : ".tunnel")
            guard Bundle(url: old)?.bundleIdentifier == identifier else { throw UpgradeIssue("Installed identity mismatch.") }
            plist["CFBundleIdentifier"] = identifier
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: new.appendingPathComponent("Info.plist"), options: .atomic)
            try profile.write(to: new.appendingPathComponent("embedded.mobileprovision"))
            mapping[part] = entitlements
        }
        try RCodesign.sign(at: app, identity: identity, options: .init(entitlements: mapping))
        let result = work.appendingPathComponent("signed.ipa")
        try fm.zipItem(at: payload, to: result, shouldKeepParent: true, compressionMethod: .deflate)
        return try Data(contentsOf: result)
    }

    private static func signingIdentity(_ url: URL, _ password: String) throws -> (Data, RCodesign.Identity) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard !password.isEmpty, (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) < 1_000_000
        else { throw UpgradeIssue("Choose a password-protected signing identity.") }
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        #if os(macOS)
        options[kSecImportToMemoryOnly as String] = true
        #endif
        var records: CFArray?
        guard SecPKCS12Import(try Data(contentsOf: url) as CFData, options as CFDictionary, &records) == errSecSuccess,
              let items = records as? [[String: Any]], items.count == 1,
              let entry = items.first?[kSecImportItemIdentity as String],
              CFGetTypeID(entry as CFTypeRef) == SecIdentityGetTypeID()
        else { throw UpgradeIssue("Cannot unlock that signing identity.") }
        let identity = entry as! SecIdentity
        var key: SecKey?
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert,
              SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
              let attributes = SecKeyCopyAttributes(key) as? [String: Any],
              attributes[kSecAttrKeyType as String] as? String == (kSecAttrKeyTypeRSA as String),
              let rsa = SecKeyCopyExternalRepresentation(key, nil) as Data?
        else { throw UpgradeIssue("A matching exportable RSA developer identity is required.") }
        let pem = "-----BEGIN RSA PRIVATE KEY-----\n" + rsa.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n-----END RSA PRIVATE KEY-----\n"
        let der = SecCertificateCopyData(cert) as Data
        return (der, .certificate(certificateDER: der, privateKeyPEM: Data(pem.utf8)))
    }
}
#endif

#if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
import SwiftUI
import UniformTypeIdentifiers

struct InstallationTrial: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @State private var checking = false
    @State private var picking = false
    @State private var confirming = false
    @State private var password = ""
    @State private var key: URL?
    @State private var running = false
    @State private var message = ""
    @State private var stage = "Preparing…"
    @AppStorage("waypoint.pendingUpgrade") private var pending = ""

    var body: some View {
        DisclosureGroup("On-device update · Experimental") {
            if !pending.isEmpty {
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String == pending
                     ? "Running the requested version " + pending
                     : "Version " + pending + " was requested but is not running. No automatic retry.")
                Button("Dismiss result") { pending = "" }
            }
            Button("Test connection only") {
                checking = true
                running = true
            }.disabled(session.status != .idle || session.isBusy)
            Text("Stop simulation before testing. The test checks the paired installer and file service without changing the app.").font(.footnote)
            if let release = updates.release, updates.package != nil {
                Text("Waypoint " + release.version + " · SHA-256").font(.caption)
                Text(release.sha256).font(.caption2.monospaced()).textSelection(.enabled)
                Text("Only use a dedicated development identity matching the installed profile. Waypoint handles the private key locally. Never send it to anyone. This does not extend profile expiration.").font(.footnote)
                Button("Choose local .p12 identity") { picking = true }
                if key != nil {
                    SecureField("Identity password", text: $password)
                    Button("Review installation") { confirming = true }.disabled(password.isEmpty || session.isBusy)
                    Button("Clear identity") { key = nil; password = "" }
                }
            }
            if !message.isEmpty { Text(message).font(.footnote) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "p12") ?? .data]) {
            key = try? $0.get()
            password = ""
        }
        .confirmationDialog("Stop location simulation and install this version? iOS may close Waypoint. Reopen it to check the result.", isPresented: $confirming, titleVisibility: .visible) {
            Button("Stop and update") {
                checking = false
                running = true
            }
        }
        .fullScreenCover(isPresented: $running) {
            WaypointUpdateScreen(externalStage: $stage)
                .task { await perform() }
        }
        .onDisappear { if !running { password = ""; key = nil } }
    }

    @MainActor private func perform() async {
        let vpn = SessionVPN.shared
        var ownsVPN = false
        let priorTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            if ownsVPN { vpn.disconnect() }
            UIApplication.shared.isIdleTimerDisabled = priorTimer
            key = nil
            password = ""
            running = false
            updates.installing = false
        }
        do {
            guard pairing.hasPairingFile, !session.isBusy, !updates.checking else { throw UpgradeIssue("Check pairing and wait for other operations to finish.") }
            updates.installing = true
            let path = pairing.pairingPath
            var payload: Data?
            var version = ""
            if !checking {
                guard let url = updates.package, let release = updates.release, let key else { throw UpgradeIssue("Select a verified release and an identity.") }
                stage = "Signing Waypoint " + release.version + " on this iPhone…"
                let secret = password
                password = ""
                payload = try await Task.detached {
                    try PersonalUpgrade.sign(url, release: release, keyFile: key, password: secret)
                }.value
                version = release.version
                try Task.checkCancellation()
                guard UIApplication.shared.applicationState == .active else { throw UpgradeIssue("Return to Waypoint and try again.") }
                guard !session.isBusy else { throw UpgradeIssue("Session is busy. Try again.") }
                if session.status != .idle || session.playing || session.joystickActive {
                    stage = "Restoring GPS…"
                    ownsVPN = true
                    session.stop(pairing: pairing, keepTunnelForUpgrade: true)
                }
            }
            guard session.status == .idle, !session.isBusy, !session.playing, !session.joystickActive else {
                throw UpgradeIssue("GPS was not confirmed stopped. Update cancelled.")
            }
            stage = "Connecting to this iPhone…"
            #if WAYPOINT_INTEGRATED
            ownsVPN = true
            try await vpn.connect()
            #else
            guard LocalDevVPN.isConnected else { throw UpgradeIssue("Turn on your existing Loopback on Wi-Fi, then retry.") }
            #endif
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active else { throw UpgradeIssue("Return to Waypoint and try again.") }
            stage = checking ? "Checking installation services…" : "Transferring update to iOS… Reopen Waypoint if it closes."
            let target = version
            let signed = payload
            try await Task.detached {
                try LocationEngine.upgradeWaypoint(pairingPath: path, payload: signed) {
                    UserDefaults.standard.set(target, forKey: "waypoint.pendingUpgrade")
                }
            }.value
            message = checking ? "Both services connected. Signing and replacement remain untested." : "iOS accepted the request. Reopen Waypoint to confirm the version."
        } catch let error as UpgradeIssue { message = error.message }
        catch { message = "Couldn’t finish " + stage.lowercased() + " No automatic retry." }
    }
}
#endif
