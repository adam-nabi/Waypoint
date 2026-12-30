import BackgroundTasks
import UserNotifications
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
            .task(id: phase == .active && automatic) {
                while phase == .active && automatic && !Task.isCancelled {
                    await updates.refreshCatalog()
                    do { try await Task.sleep(nanoseconds: 300_000_000_000) }
                    catch { return }
                }
            }
            .task(id: phase) {
                if phase == .background { updates.scheduleRefresh() }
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
        .backgroundTask(.appRefresh(WaypointUpdates.refreshID)) {
            await WaypointUpdates.shared.refreshInBackground()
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
    @Published private(set) var catalog = LiveCatalog.bundled
    @Published private(set) var refreshingCatalog = false
    @Published private(set) var catalogNote = ""
    private let catalogFile = URL.applicationSupportDirectory.appendingPathComponent("WaypointCatalog.json")

    private init() {
        if let bytes = try? Data(contentsOf: catalogFile),
           let saved = LiveCatalog.decode(bytes, after: 0) {
            catalog = saved
        }
    }

    func refreshCatalog() async {
        guard !refreshingCatalog else { return }
        refreshingCatalog = true
        defer { refreshingCatalog = false }
        do {
            let url = URL(string: "https://raw.githubusercontent.com/adam-nabi/Waypoint/main/live.json")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            let (bytes, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let candidate = LiveCatalog.decode(bytes, after: 0) else {
                throw URLError(.badServerResponse)
            }
            guard candidate.revision > catalog.revision else {
                catalogNote = "Using the latest saved presets."
                return
            }
            try FileManager.default.createDirectory(at: catalogFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: catalogFile, options: .atomic)
            catalog = candidate
            catalogNote = "New presets applied."
        } catch {
            if !Task.isCancelled { catalogNote = "Couldn’t refresh presets. Your saved options are still available." }
        }
    }

    private var checked: Date?
    @Published var package: URL?
    static let guide = URL(string: WaypointFeed.base + "/blob/main/INSTALL.md")!
    private var release: WaypointFeed.Release?

    nonisolated static let refreshID = "app.waypoint.gpsstudio.updates"
    @Published var scheduleNote = ""
    private var enabled: Bool {
        UserDefaults.standard.object(forKey: "waypoint.updateChecks") as? Bool ?? true
    }

    func scheduleRefresh() {
        let scheduler = BGTaskScheduler.shared
        guard enabled else {
            scheduler.cancel(taskRequestWithIdentifier: Self.refreshID)
            scheduleNote = ""
            showBanner = false
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        let next = UserDefaults.standard.object(forKey: "waypoint.nextRefresh") as? Date
        let date = next.flatMap { $0 > Date() ? $0 : nil } ?? Date().addingTimeInterval(6 * 3600)
        request.earliestBeginDate = date
        do {
            try scheduler.submit(request)
            UserDefaults.standard.set(date, forKey: "waypoint.nextRefresh")
            scheduleNote = ""
        } catch {
            scheduleNote = "Background checks unavailable. Check Background App Refresh in iPhone Settings. Waypoint also checks when opened."
        }
    }

    func refreshInBackground() async {
        UserDefaults.standard.removeObject(forKey: "waypoint.nextRefresh")
        scheduleRefresh()
        guard enabled else { return }
        await refreshCatalog()
        guard !checking, !Task.isCancelled, RunningWaypoint.session.status == .idle else { return }
        await check(force: true, background: true)
    }

    private func announce(_ version: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let defaults = UserDefaults.standard
        guard enabled, settings.authorizationStatus == .authorized,
              defaults.string(forKey: "waypoint.notified") != version,
              defaults.string(forKey: "waypoint.later") != version else { return }
        let content = UNMutableNotificationContent()
        content.title = "Waypoint " + version + " is ready"
        #if WAYPOINT_INTEGRATED
        content.body = "A new Waypoint One build is available for signing."
        #else
        content.body = "Open Waypoint to finish installing the update."
        #endif
        do {
            try await center.add(UNNotificationRequest(identifier: Self.refreshID, content: content, trigger: nil))
            defaults.set(version, forKey: "waypoint.notified")
        } catch { /* The map banner also offers the update. */ }
    }

    func check(force: Bool = false, background: Bool = false) async {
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
            let file = folder.appendingPathComponent(WaypointFeed.filename)
            guard let latest else {
                package = nil
                release = nil
                available = nil
                showBanner = false
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.refreshID])
                try? FileManager.default.removeItem(at: file)
                checked = Date()
                note = "Waypoint is up to date."
                return
            }
            if release?.version != latest.version {
                release = nil
                package = nil
                available = nil
                showBanner = false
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
                try Task.checkCancellation()
                try Data(contentsOf: temp, options: .mappedIfSafe).write(to: file, options: .atomic)
            }
            try Task.checkCancellation()
            checked = Date()
            release = latest
            available = latest.version
            package = file
            showBanner = (force && !background) || UserDefaults.standard.string(forKey: "waypoint.later") != latest.version
            note = "Version " + latest.version + " downloaded and checked. Sign to finish."
            if background { await announce(latest.version) }
        } catch {
            note = "Couldn’t prepare the update. Check your connection and retry."
        }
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
        guard LocalDevVPN.isConnected else {
            session.lastError = "Turn on WireGuard Loopback on Wi-Fi, then tap Update again."
            return
        }
        UIApplication.shared.open(url) { opened in
            if !opened {
                self.note = "Install a-Shell mini and siboot, or save the IPA for your signer."
                session.lastError = self.note
            }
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
