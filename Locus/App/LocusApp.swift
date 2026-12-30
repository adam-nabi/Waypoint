import CryptoKit
import SwiftUI
import AppIntents

@MainActor
private enum RunningWaypoint {
    static let session = SpoofSession()
    static let pairing = PairingStore()
}

struct TeleportSelectedPinIntent: AppIntent {
    static var title: LocalizedStringResource = "Teleport to Selected Pin"
    static var description = IntentDescription("Select a pin in Waypoint first. Returns true when the location service accepts it.")
    static var openAppWhenRun: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let session = RunningWaypoint.session
        // Return false on normal errors so the next Shortcut action can restore data.
        let success = await session.connectSelectedPin(RunningWaypoint.pairing)
        return .result(value: success)
    }
}
import UIKit

@main
struct LocusApp: App {
    @StateObject private var updates = WaypointUpdates.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("waypoint.updateChecks") private var automatic = true
    @StateObject private var session = RunningWaypoint.session
    @StateObject private var pairing = RunningWaypoint.pairing
    @AppStorage(SetupGate.defaultsKey) private var setupComplete = false

    /// Map when setup finished, or when already paired outside this walkthrough.
    private var showMap: Bool {
        setupComplete || (pairing.hasPairingFile && !SetupGate.isInProgress)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if showMap {
                    RootView()
                } else {
                    SetupFlowView(initialStep: SetupGate.initialStep(hasPairingFile: pairing.hasPairingFile)) {
                        SetupGate.markComplete()
                        setupComplete = true
                    }
                }
            }
            .environmentObject(updates)
            .task(id: phase) {
                if phase == .active { SessionVPN.shared.finishDisconnect() }
                if phase == .active && automatic { await updates.check() }
            }
            .environmentObject(session)
            .environmentObject(pairing)
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                handleIncoming(url)
            }
            .onAppear {
                if !setupComplete, pairing.hasPairingFile, !SetupGate.isInProgress {
                    SetupGate.markComplete()
                    setupComplete = true
                }
            }
        }
    }

    private func handleIncoming(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ["plist", "mobiledevicepairing", "mobiledevicepair"].contains(ext) {
            try? pairing.importPairing(from: url)
        } else if ext == "gpx" {
            NotificationCenter.default.post(name: .locusImportGPX, object: url)
        }
    }
}

extension Notification.Name {
    static let locusImportGPX = Notification.Name("locusImportGPX")
}

@MainActor
final class WaypointUpdates: ObservableObject {
    static let shared = WaypointUpdates()
    @Published var available: String?
    @Published var checking = false
    @Published var note = "Checks GitHub for new releases."
    @Published var showBanner = false
    private var checked: Date?
    @Published var package: URL?
    static let guide = URL(string: WaypointFeed.base + "/blob/main/INSTALL.md")!
    private var release: WaypointFeed.Release?

    func check(force: Bool = false) async {
        #if WAYPOINT_INTEGRATED
        return
        #else
        guard !checking else { return }
        if !force, let checked, Date().timeIntervalSince(checked) < 21600 { return }
        checking = true
        defer { checking = false }
        do {
            let request = URLRequest(url: URL(string: WaypointFeed.source)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 100000,
                  let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            else { throw URLError(.badServerResponse) }
            let latest = try JSONDecoder().decode(WaypointFeed.self, from: data).update(from: current)
            let folder = URL.cachesDirectory.appendingPathComponent("WaypointUpdates", isDirectory: true)
            let file = folder.appendingPathComponent("Waypoint.ipa")
            package = nil
            release = nil
            available = nil
            showBanner = false
            guard let latest else {
                try? FileManager.default.removeItem(at: file)
                checked = Date()
                note = "Waypoint is up to date."
                return
            }
            note = "Preparing Waypoint " + latest.version + "…"
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !Self.matches(file, latest) {
                let (temp, reply) = try await URLSession.shared.download(from: URL(string: latest.downloadURL)!)
                defer { try? FileManager.default.removeItem(at: temp) }
                guard (reply as? HTTPURLResponse)?.statusCode == 200, Self.matches(temp, latest) else {
                    note = "Update verification failed. Try again later."
                    return
                }
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: temp, to: file)
            }
            try Task.checkCancellation()
            checked = Date()
            release = latest
            available = latest.version
            package = file
            showBanner = force || UserDefaults.standard.string(forKey: "waypoint.later") != latest.version
            note = "Version " + latest.version + " downloaded and checked. Sign to finish."
        } catch {
            note = "Couldn’t prepare the update. Check your connection and retry."
        }
        #endif
    }

    private static func matches(_ file: URL, _ release: WaypointFeed.Release) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              (attrs[.size] as? NSNumber)?.intValue == release.size,
              let bytes = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == release.sha256
    }

    func install(_ session: SpoofSession) {
        guard let url = release?.installerURL, !checking, !session.isBusy,
              session.status == .idle, !session.playing, !session.joystickActive,
              LocationEngine.prepareForInstaller() else {
            note = "Stop the session and wait for the update check to finish first."
            return
        }
        UIApplication.shared.open(url) { opened in
            if !opened { self.note = "Install a-Shell mini and siboot, or save the IPA for your signer." }
        }
    }

    func copyCommand() {
        guard let release else { return }
        UIPasteboard.general.string = "siboot install " + release.downloadURL
        note = "Stop the session, close Waypoint and paste into a-Shell mini."
    }
}

#if !WAYPOINT_INTEGRATED
struct WaypointUpdateIntent: AppIntent {
    static var title: LocalizedStringResource = "Check for Waypoint Update"
    static var description = IntentDescription("Downloads and checks the latest release. Returns true if a new version is ready and Waypoint is idle.")
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let updates = WaypointUpdates.shared
        let session = RunningWaypoint.session
        guard !session.isBusy, session.status == .idle else { return .result(value: false) }
        await updates.check(force: true)
        let ready = updates.package != nil && !session.isBusy && session.status == .idle && LocationEngine.prepareForInstaller()
        return .result(value: ready)
    }
}
#endif
