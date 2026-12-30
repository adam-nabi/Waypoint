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

struct UpdateIdentity: Codable, Sendable {
    let archive: Data
    let password: String

    init(file: URL, password: String) throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard !password.isEmpty, (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) < 1_000_000
        else { throw UpgradeIssue("Choose a password-protected signing identity.") }
        archive = try Data(contentsOf: file)
        self.password = password
    }

    #if os(iOS)
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "app.waypoint.update.identity.v1",
         kSecAttrAccount as String: Bundle.main.bundleIdentifier ?? "Waypoint",
         kSecAttrSynchronizable as String: false]
    }

    func save() throws {
        guard let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
        else { throw UpgradeIssue("Enable an iPhone passcode to save your identity.") }
        var request = Self.query
        request[kSecAttrAccessControl as String] = access
        request[kSecValueData as String] = try PropertyListEncoder().encode(self)
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw UpgradeIssue("Could not save the identity in Keychain (\(status)). Forget any previous identity or continue without saving.")
        }
    }

    static func load() throws -> UpdateIdentity {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? PropertyListDecoder().decode(Self.self, from: data)
        else { throw UpgradeIssue("Identity locked or unavailable (\(status)). Retry or forget it and choose the file again.") }
        return value
    }

    static func forget() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
    #endif
}

// Only sign the verified Waypoint One release, with the installed app's exact
// profiles and entitlements. No account login or provisioning service here.
enum PersonalUpgrade {
    // Preflight only the running bundle's embedded profile. Preserve the
    // original CMS bytes for iOS to validate during installation.
    static func checkProfile(_ profile: Data, certificate: Data, component: String) throws {
        guard let start = profile.range(of: Data("<plist".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.upperBound..<profile.endIndex),
              let fields = (try? PropertyListSerialization.propertyList(
                  from: profile.subdata(in: start.lowerBound..<end.upperBound), format: nil)) as? [String: Any],
              let allowed = fields["DeveloperCertificates"] as? [Data], !allowed.isEmpty,
              let expiration = fields["ExpirationDate"] as? Date
        else { throw UpgradeIssue("Could not read the installed " + component + " provisioning profile.") }
        guard expiration > Date() else { throw UpgradeIssue("The " + component + " profile expired. Renew it with the original installer.") }
        guard allowed.contains(certificate) else {
            throw UpgradeIssue("The .p12 certificate is not listed in the installed " + component + " profile. Choose the identity used for this installation.")
        }
    }

    static func sign(_ package: URL, release: WaypointFeed.Release, keyFile: URL, password: String) throws -> Data {
        try sign(package, release: release, credential: UpdateIdentity(file: keyFile, password: password))
    }

    static func sign(_ package: URL, release: WaypointFeed.Release, credential: UpdateIdentity) throws -> Data {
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
        let certificate: Data
        let identity: RCodesign.Identity
        do { (certificate, identity) = try signingIdentity(credential.archive, credential.password) }
        catch let issue as UpgradeIssue { throw issue }
        catch { throw UpgradeIssue("Could not read the .p12 file. Choose a local copy in Files.") }
        for part in parts {
            let old = part.isEmpty ? bundle : bundle.appendingPathComponent(part)
            let new = part.isEmpty ? app : app.appendingPathComponent(part)
            let profile = try Data(contentsOf: old.appendingPathComponent("embedded.mobileprovision"))
            let info = try Data(contentsOf: new.appendingPathComponent("Info.plist"))
            guard var plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == (part.isEmpty ? "app.waypoint.gpsstudio" : "app.waypoint.gpsstudio.tunnel"),
                  plist["CFBundleExecutable"] as? String == (part.isEmpty ? "Locus" : "WaypointTunnel"),
                  plist["CFBundleShortVersionString"] as? String == release.version
            else { throw UpgradeIssue("The downloaded bundle ID, executable or version differs from the expected release.") }
            let component = part.isEmpty ? "app" : "VPN extension"
            try checkProfile(profile, certificate: certificate, component: component)
            guard let entitlements = try? RCodesign.entitlements(at: old)
            else { throw UpgradeIssue("Could not read the installed " + component + " entitlements.") }
            // Preserve the already provisioned identity, including the personal team suffix.
            let identifier = installedID + (part.isEmpty ? "" : ".tunnel")
            guard Bundle(url: old)?.bundleIdentifier == identifier else { throw UpgradeIssue("Installed identity mismatch.") }
            plist["CFBundleIdentifier"] = identifier
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: new.appendingPathComponent("Info.plist"), options: .atomic)
            try profile.write(to: new.appendingPathComponent("embedded.mobileprovision"))
            mapping[part] = entitlements
        }
        do { try RCodesign.sign(at: app, identity: identity, options: .init(entitlements: mapping)) }
        catch { throw UpgradeIssue("The identity matched but code signing failed before transfer.") }
        let result = work.appendingPathComponent("signed.ipa")
        try fm.zipItem(at: payload, to: result, shouldKeepParent: true, compressionMethod: .deflate)
        return try Data(contentsOf: result)
    }

    private static func signingIdentity(_ archive: Data, _ password: String) throws -> (Data, RCodesign.Identity) {
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        #if os(macOS)
        options[kSecImportToMemoryOnly as String] = true
        #endif
        var records: CFArray?
        guard SecPKCS12Import(archive as CFData, options as CFDictionary, &records) == errSecSuccess,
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

struct LastInstallResult: View {
    @AppStorage("waypoint.install.message") private var message = ""
    @AppStorage("waypoint.install.target") private var target = ""
    @AppStorage("waypoint.install.time") private var time = 0.0
    @AppStorage("waypoint.pendingUpgrade") private var pending = ""

    var body: some View {
        if !message.isEmpty {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
            VStack(alignment: .leading, spacing: 5) {
                Text("Last update attempt · " + target).font(.headline)
                Text(version == target ? "Running Waypoint " + version : message).font(.callout)
                Text("Installed " + version + " · " + Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .standard))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Button("Dismiss result") { message = ""; pending = "" }
        }
    }
}

struct AutomaticUpdateScreen: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @State private var running = false
    @State private var stage = "Preparing…"
    @State private var returningHome = false
    @State private var finished = false
    var body: some View {
        ZStack {
            InstallationTrial(running: $running, stage: $stage, returningHome: $returningHome, automatic: true, onFinish: { finished = true })
            if finished {
                VStack(spacing: 20) {
                    LastInstallResult()
                    Button("Done") { updates.autoWindow?.dismiss(animated: true) }.buttonStyle(.borderedProminent)
                }.padding()
            } else {
                WaypointUpdateScreen(externalStage: $stage, leaving: returningHome)
            }
        }
        .interactiveDismissDisabled()
    }
}

struct InstallationTrial: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @State private var expanded = true
    @State private var testing = false
    @State private var showResult = false
    @AppStorage("waypoint.probe.result") private var testResult = ""
    @AppStorage("waypoint.probe.time") private var testTime = 0.0
    @AppStorage("waypoint.probe.passed") private var passed = false
    private var testTitle: String { passed ? "Connection successful" : "Connection failed" }
    @AppStorage("waypoint.identity.saved") private var saved = false
    @State private var remember = false
    @State private var deletionFailed = false
    @State private var picking = false
    @State private var confirming = false
    @State private var password = ""
    @State private var key: URL?
    @Binding var running: Bool
    @Binding var stage: String
    @Binding var returningHome: Bool
    var automatic = false
    var onFinish: (() -> Void)? = nil
    @State private var started = false
    @AppStorage("waypoint.install.message") private var message = ""
    @AppStorage("waypoint.install.target") private var targetVersion = ""
    @AppStorage("waypoint.install.time") private var attemptTime = 0.0
    @AppStorage("waypoint.pendingUpgrade") private var pending = ""

    var body: some View {
        if automatic {
            Color.clear.onAppear {
                guard !started else { return }
                started = true
                begin()
            }
        } else {
            controls
        }
    }

    private var controls: some View {
        DisclosureGroup("On-device update · Experimental", isExpanded: $expanded) {
            if !pending.isEmpty && message.isEmpty {
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String == pending
                     ? "Running the requested version " + pending
                     : "Version " + pending + " was requested but is not running. No automatic retry.")
                Button("Dismiss result") { pending = "" }
            }
            Button("Test connection only") {
                guard !testing, !updates.installing else { return }
                testing = true
                stage = "Checking connection…"
                Task { @MainActor in await perform(checking: true) }
            }.disabled(session.status != .idle || session.isBusy || testing || updates.installing)
            if testing {
                ProgressView(stage)
            } else if !testResult.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Connection test · " + testTitle, systemImage: passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(passed ? Color.green : Color.orange)
                    Text(testResult).font(.callout)
                    Text(Date(timeIntervalSince1970: testTime).formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Stop simulation first. This checks the installer and file service without installing anything.").font(.footnote)
            }
            if saved {
                Label("Signing identity saved on this iPhone", systemImage: "lock.fill")
                Button("Forget saved identity", role: .destructive) {
                    deletionFailed = !UpdateIdentity.forget()
                    if !deletionFailed { saved = false; remember = false }
                }.disabled(updates.installing || testing)
                if deletionFailed { Text("Keychain could not remove the identity. Try again.") }
            }
            if !testing, let release = updates.release, updates.package != nil {
                Text("Waypoint " + release.version + " · SHA-256").font(.caption)
                Text(release.sha256).font(.caption2.monospaced()).textSelection(.enabled)
                Text("Only use a dedicated development identity matching the installed profile. Waypoint handles the private key locally. Never send it to anyone. This does not extend profile expiration.").font(.footnote)
                if !saved {
                    Button("Choose local .p12 identity") { picking = true }
                    if key != nil {
                        SecureField("Identity password", text: $password)
                        Toggle("Remember on this iPhone", isOn: $remember)
                        if remember {
                            Text("Save the .p12 and password in this device’s Keychain after signing. Future approvals use Face ID, Touch ID or your passcode.").font(.footnote)
                        }
                        Button("Clear identity") { key = nil; password = ""; remember = false }
                    }
                }
                if saved || key != nil {
                    Button("Review installation") { confirming = true }
                        .disabled((!saved && password.isEmpty) || session.isBusy || updates.installing)
                }
            }

        }
        .alert(testTitle, isPresented: $showResult) {
            Button("OK", role: .cancel) {}
        } message: { Text(testResult) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "p12") ?? .data]) {
            key = try? $0.get()
            password = ""
        }
        .confirmationDialog("Stop location simulation and install this version? iOS may close Waypoint. Reopen it to check the result.", isPresented: $confirming, titleVisibility: .visible) {
            Button("Stop and update") { begin() }
        }
        .onDisappear { if !running { password = ""; key = nil } }
    }

    @MainActor private func begin() {
        guard !testing, !updates.installing, !running, !updates.checking,
              let release = updates.release, updates.package != nil,
              !automatic || (saved && UIApplication.shared.applicationState == .active) else {
            if automatic { updates.autoWindow?.dismiss(animated: false) }
            return
        }
        pending = ""
        targetVersion = release.version
        attemptTime = Date().timeIntervalSince1970
        message = "Update interrupted before confirmation. Check the installed version."
        stage = "Preparing…"
        returningHome = false
        running = true
        Task { @MainActor in await perform(checking: false) }
    }

    @MainActor private func awaitForeground(_ point: String) async throws {
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            try Task.checkCancellation()
            let state = UIApplication.shared.applicationState
            switch UpgradeReadiness.decide(active: state == .active, background: state == .background,
                                           elapsed: ProcessInfo.processInfo.systemUptime - start) {
            case .proceed: return
            case .wait:
                stage = "Waiting for Waypoint to become active " + point + "…"
                try await Task.sleep(nanoseconds: 100_000_000)
            case .stopped:
                throw UpgradeIssue("Waypoint went into the background " + point + ". No update was sent. Reopen Waypoint and retry.")
            case .timedOut:
                throw UpgradeIssue("Waypoint stayed inactive for 15 seconds " + point + ". Close any system prompts and retry.")
            }
        }
    }

    @MainActor private func requestHome(_ scene: UIWindowScene?) {
        guard let scene, scene.activationState == .foregroundActive else { return }
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { _ in
            // The swipe instruction is already visible if UIKit declines.
        }
    }

    @MainActor private func perform(checking: Bool) async {
        var connected = false
        var result = ""
        let vpn = SessionVPN.shared
        var ownsVPN = false
        let priorTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            if ownsVPN { vpn.disconnect() }
            UIApplication.shared.isIdleTimerDisabled = priorTimer
            updates.installing = false
            if checking {
                passed = connected
                testResult = result
                testTime = Date().timeIntervalSince1970
                testing = false
                showResult = true
            } else {
                key = nil
                password = ""
                message = result
                running = false
                onFinish?()
            }
        }
        do {
            guard pairing.hasPairingFile else { throw UpgradeIssue("Waypoint has no pairing file. Pair this iPhone in Settings and try again.") }
            guard !session.isBusy, !updates.checking else { throw UpgradeIssue("Wait for the current operation to finish and try again.") }
            updates.installing = true
            let path = pairing.pairingPath
            var payload: Data?
            var version = ""
            if !checking {
                guard let url = updates.package, let release = updates.release else { throw UpgradeIssue("Select a verified release and an identity.") }
                stage = "Signing Waypoint " + release.version + " on this iPhone…"
                let secret = password
                password = ""
                let file = key
                let reuse = saved
                let persist = remember && !reuse
                payload = try await Task.detached {
                    let credential: UpdateIdentity
                    if reuse {
                        credential = try UpdateIdentity.load()
                    } else if let file {
                        do { credential = try UpdateIdentity(file: file, password: secret) }
                        catch { throw UpgradeIssue("Choose a readable password-protected .p12 file in Files.") }
                    } else { throw UpgradeIssue("Choose your signing identity.") }
                    let bytes = try PersonalUpgrade.sign(url, release: release, credential: credential)
                    if persist {
                        try Task.checkCancellation()
                        try credential.save()
                    }
                    return bytes
                }.value
                if persist { saved = true }
                remember = false
                version = release.version
                try await awaitForeground("after signing")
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
            try await awaitForeground("after connecting")
            guard session.status == .idle, !session.isBusy, !session.playing, !session.joystickActive else {
                throw UpgradeIssue("The GPS session changed while waiting. Stop simulation and retry.")
            }
            stage = checking ? "Checking installation services…" : "Transferring update to iOS… Reopen Waypoint if it closes."
            let target = version
            if !checking { message = "Transfer started. Reopen Waypoint to check the installed version." }
            let signed = payload
            let progress = Progress(totalUnitCount: 102)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive && $0.windows.contains(where: { $0.isKeyWindow }) }
            let watcher = Task { @MainActor () -> Bool in
                guard !checking else { return false }
                var plan = UpdateExit()
                while !Task.isCancelled {
                    let units = progress.completedUnitCount
                    switch plan.step(units: units, now: ProcessInfo.processInfo.systemUptime) {
                    case .wait:
                        returningHome = false
                        if units >= 2 { stage = "Installing with iOS · " + String(units - 2) + "%" }
                        else if units == 1 { stage = "Waiting for the iOS installer…" }
                    case .explain:
                        returningHome = true
                        stage = "Swipe up to go Home. iOS hasn’t confirmed the update. Reopen Waypoint to check the version."
                    case .dismiss:
                        returningHome = true
                        stage = "Swipe up to go Home if Waypoint stays open. Reopen it to check the version."
                        message = "iOS reported progress. Reopen Waypoint to check the installed version."
                        UIApplication.shared.isIdleTimerDisabled = priorTimer
                        requestHome(scene)
                        return true
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                return false
            }
            defer { watcher.cancel() }
            try await Task.detached {
                try LocationEngine.upgradeWaypoint(pairingPath: path, payload: signed, progress: progress) {
                    UserDefaults.standard.set(target, forKey: "waypoint.pendingUpgrade")
                }
            }.value
            watcher.cancel()
            let alreadyRequested = await watcher.value
            connected = true
            if checking {
                result = "The installer and file service both responded. This test did not sign or install an update."
            } else {
                result = "iOS confirmed the update request. Swipe up to go Home if Waypoint stays open, then reopen it to check the version."
                message = result
                if !alreadyRequested { requestHome(scene) }
            }
        } catch let error as UpgradeIssue { result = error.message }
        catch { result = checking ? "The local connection could not finish. Check Wi-Fi and VPN access, then retry." : "Couldn’t finish " + stage.lowercased() + " No automatic retry." }
    }
}
#endif
