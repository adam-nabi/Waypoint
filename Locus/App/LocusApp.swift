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
        guard !WaypointUpdates.shared.installing else { return .result(value: false) }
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
                guard phase == .active else { return }
                var first = true
                while !Task.isCancelled {
                    if !updates.reviewing && updates.autoWindow == nil {
                        await updates.check(force: first)
                        first = false
                    }
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) }
                    catch { return }
                }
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
        guard !updates.installing else { return }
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

    @Published private(set) var canRestore = false
    private let previousFile = URL.applicationSupportDirectory.appendingPathComponent("WaypointPrevious.json")

    func restorePrevious() {
        guard !refreshingCatalog else { return }
        do {
            let bytes = try Data(contentsOf: previousFile)
            guard let previous = LiveCatalog.decode(bytes, after: -1), previous.revision < catalog.revision else {
                throw URLError(.badServerResponse)
            }
            try bytes.write(to: catalogFile, options: .atomic)
            catalog = previous
            canRestore = false
            try? FileManager.default.removeItem(at: previousFile)
            catalogNote = "Restored previous presets. Preset refresh is paused."
        } catch { catalogNote = "Couldn’t restore presets. Your current version is unchanged." }
    }

    private init() {
        canRestore = FileManager.default.fileExists(atPath: previousFile.path)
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
            let (bytes, response) = try await Self.transfer.data(for: request)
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
            try JSONEncoder().encode(catalog).write(to: previousFile, options: .atomic)
            try bytes.write(to: catalogFile, options: .atomic)
            catalog = candidate
            canRestore = true
            catalogNote = "Live update applied."
        } catch {
            if !Task.isCancelled { catalogNote = "Couldn’t refresh presets. Your saved options are still available." }
        }
    }

    private static let transfer: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()
    private var checked: Date?
    @Published var package: URL?
    static let guide = URL(string: WaypointFeed.base + "/blob/main/INSTALL.md")!
    private(set) var release: WaypointFeed.Release?
    @Published var installing = false
    var reviewing = false
    weak var autoWindow: UIViewController?
    #if WAYPOINT_PERSONAL || WAYPOINT_INTEGRATED
    func startIfReady(session: SpoofSession, pairing: PairingStore) {
        guard package != nil, !checking, !installing, !reviewing, autoWindow == nil else { return }
        let defaults = UserDefaults.standard
        guard ForegroundInstall.ready(version: release?.version,
            attempted: defaults.string(forKey: "waypoint.install.target"),
            active: UIApplication.shared.applicationState == .active,
            busy: session.isBusy, saved: defaults.bool(forKey: "waypoint.identity.saved"),
            paired: pairing.hasPairingFile,
            connected: session.network == "Wi-Fi" && (SessionVPN.shared.automatic || LocalDevVPN.isConnected))
        else { return }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
            var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
              presenter.viewIfLoaded?.window != nil, !(presenter is UIAlertController),
              !(presenter is UIDocumentPickerViewController) else { return }
        let controller = UIHostingController(rootView: AutomaticUpdateScreen()
            .environmentObject(self).environmentObject(session).environmentObject(pairing)
            .preferredColorScheme(.dark))
        controller.modalPresentationStyle = .fullScreen
        controller.isModalInPresentation = true
        autoWindow = controller
        presenter.present(controller, animated: true)
    }
    #endif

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
            scheduleNote = "Background checks are unavailable. You can still check for updates and test the connection here."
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
              defaults.string(forKey: "waypoint.notified") != version else { return }
        let content = UNMutableNotificationContent()
        content.title = "Waypoint " + version + " is ready"
        #if WAYPOINT_INTEGRATED
        content.body = "A new Waypoint One build is available for signing."
        #else
        content.body = "Download verified. This app build still requires signing."
        #endif
        do {
            try await center.add(UNNotificationRequest(identifier: Self.refreshID, content: content, trigger: nil))
            defaults.set(version, forKey: "waypoint.notified")
        } catch { /* The map banner also offers the update. */ }
    }

    func check(force: Bool = false, background: Bool = false) async {
        guard !checking, !installing else { return }
        if !force, let checked, Date().timeIntervalSince(checked) < (background ? 21600 : 55) { return }
        checking = true
        package = nil
        release = nil
        available = nil
        showBanner = false
        note = "Checking for releases…"
        defer { checking = false }
        do {
            let request = URLRequest(url: URL(string: WaypointFeed.source)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await Self.transfer.data(for: request)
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
            note = "Preparing Waypoint " + latest.version + "…"
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !Self.matches(file, latest) {
                note = "Downloading Waypoint " + latest.version + "…"
                let (temp, reply) = try await Self.transfer.download(for: URLRequest(url: URL(string: latest.downloadURL)!, timeoutInterval: 30))
                note = "Verifying download…"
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
            showBanner = true
            note = "Download verified. Ready to install."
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
            note = "Turn on Loopback on Wi-Fi, then try again."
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

struct WaypointUpdateScreen: View {
    @Binding var externalStage: String
    private let leaving: Bool
    private let controlled: Bool
    init(externalStage: Binding<String>? = nil, leaving: Bool = false) {
        self.leaving = leaving
        _externalStage = externalStage ?? .constant("")
        controlled = externalStage != nil
    }
    @EnvironmentObject private var updates: WaypointUpdates
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var busy = true
    @State private var spin = false
    @State private var stage = ""
    @State private var options = false
    @EnvironmentObject private var session: SpoofSession
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.025, green: 0.19, blue: 0.24), .black],
                           center: .center, startRadius: 0, endRadius: 490).ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                if leaving {
                    Image(systemName: "arrow.up.circle").font(.system(size: 78)).foregroundStyle(.cyan)
                } else {
                    ZStack {
                        Circle().stroke(.white.opacity(0.09), lineWidth: 6)
                        Circle().trim(from: 0.02, to: busy ? 0.95 : 1)
                            .stroke(AngularGradient(colors: [.cyan.opacity(0.12), .blue, .mint, .cyan], center: .center),
                                    style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .shadow(color: .cyan.opacity(0.4), radius: 12)
                            .rotationEffect(.degrees(spin && busy && !reduceMotion ? 360 : 0))
                            .animation(busy && !reduceMotion ? .linear(duration: 1.35).repeatForever(autoreverses: false) : nil, value: spin)
                        Image(systemName: "location.north.fill").font(.system(size: 44)).foregroundStyle(.cyan)
                    }
                    .frame(width: 142, height: 142).accessibilityHidden(true)
                }
                Text(leaving ? "Return Home" : busy ? "Updating" : (updates.available.map { "Available " + $0 } ?? "Waypoint")).font(.largeTitle.bold())
                if !busy {
                    Text("Installed " + version).font(.headline).foregroundStyle(.cyan)
                }
                Text(controlled ? externalStage : (stage.isEmpty ? updates.note : stage)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal)
                Spacer()
                if !busy {
                    if updates.package != nil {
                        #if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
                        Button("Review on-device update") { options = true }
                            .buttonStyle(.borderedProminent).foregroundStyle(.black)
                        #else
                        Button("Install with siboot") { updates.install(session) }
                            .buttonStyle(.borderedProminent).foregroundStyle(.black)
                            .disabled(updates.checking || updates.installing)
                        #endif
                    }
                    Button("Done") { dismiss() }
                        .buttonStyle(.bordered)
                    #if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
                    if updates.package == nil {
                        Button("More options") { options = true }.font(.footnote)
                    }
                    #else
                    Button("More options") { options = true }.font(.footnote)
                    #endif
                }
            }.padding(24).tint(.cyan).controlSize(.large)
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onAppear { if !controlled { updates.reviewing = true } }
        .onDisappear { if !controlled { updates.reviewing = false } }
        .sheet(isPresented: $options) { UpdateOptions() }
        .task {
            if controlled { spin = true; return }
            stage = "Checking routes, speeds and timers…"
            spin = true
            defer { busy = false; spin = false }
            if !updates.refreshingCatalog { await updates.refreshCatalog() }
            stage = ""
            if updates.checking {
                while updates.checking && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            } else if !Task.isCancelled {
                await updates.check(force: true)
            }
        }
    }
}
