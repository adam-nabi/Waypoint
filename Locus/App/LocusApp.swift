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
    @StateObject private var updates = WaypointUpdates()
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
    @Published var available: String?
    @Published var checking = false
    @Published var note = "Checks GitHub for new releases."
    @Published var showBanner = false
    private var checked: Date?
    static let install = "siboot install https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa"

    private struct Feed: Decodable {
        struct AppEntry: Decodable {
            struct Release: Decodable { let version: String }
            let bundleIdentifier: String
            let versions: [Release]
        }
        let apps: [AppEntry]
    }

    func check(force: Bool = false) async {
        guard !checking else { return }
        if !force, let checked, Date().timeIntervalSince(checked) < 21600 { return }
        checking = true
        defer { checking = false }
        do {
            let url = URL(string: "https://github.com/adam-nabi/Waypoint/releases/latest/download/source.json")!
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 100000,
                  let latest = try JSONDecoder().decode(Feed.self, from: data).apps.first(where: {
                      $0.bundleIdentifier == "app.waypoint.gpsstudio"
                  })?.versions.first?.version,
                  latest.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            else { throw URLError(.badServerResponse) }
            checked = Date()
            let newer = latest.compare(current, options: .numeric) == .orderedDescending
            available = newer ? latest : nil
            showBanner = newer && (force || UserDefaults.standard.string(forKey: "waypoint.later") != latest)
            note = newer ? "Version \(latest) is available." : "Waypoint is up to date."
        } catch {
            note = "Couldn’t check GitHub. Try again when online."
        }
    }

    func copyCommand() {
        UIPasteboard.general.string = Self.install
        note = "Command copied. Stop any session, close Waypoint, then paste into the a-Shell mini terminal."
        showBanner = false
    }
}
