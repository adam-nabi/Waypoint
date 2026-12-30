import SwiftUI
import NetworkExtension
import Network

struct RootView: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @AppStorage("waypoint.pendingUpgrade") private var pendingUpgrade = ""
    @State private var link = ""
    @State private var showSettings = false
    @State private var reviewUpdate = false
    @State private var showPlaces = false

    var body: some View {
        // Bottom chrome is a sibling overlay aligned to the bottom — no full-screen
        // Spacer layer that can steal / pass map taps through the tray.
        ZStack(alignment: .bottom) {
            MapHomeView()

            VStack(spacing: 6) {
                if UpdateReceipt.confirmed(pending: pendingUpgrade,
                    installed: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) {
                    Label("Waypoint " + pendingUpgrade + " installed", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.bold()).padding().background(.regularMaterial, in: Capsule())
                        .task(id: pendingUpgrade) {
                            let shown = pendingUpgrade
                            do { try await Task.sleep(nanoseconds: 8_000_000_000) }
                            catch { return }
                            if pendingUpgrade == shown { pendingUpgrade = "" }
                        }
                }
                if updates.showBanner, let version = updates.available, session.status == .idle, !session.isBusy {
                    if !UserDefaults.standard.bool(forKey: "waypoint.identity.saved") ||
                        UserDefaults.standard.string(forKey: "waypoint.install.target") == version {
                        Button("Update setup · " + version) { reviewUpdate = true }
                            .disabled(updates.checking || updates.refreshingCatalog || updates.installing)
                            .font(.subheadline.bold()).padding().background(.regularMaterial, in: Capsule())
                    } else if session.network != "Wi-Fi" || (!SessionVPN.shared.automatic && !LocalDevVPN.isConnected) {
                        Text("Update waiting for Wi-Fi and local VPN")
                            .font(.footnote).padding().background(.regularMaterial, in: Capsule())
                    }
                }
                BottomControlsView(
                showSettings: $showSettings,
                showPlaces: $showPlaces
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .fullScreenCover(isPresented: $reviewUpdate) { WaypointUpdateScreen() }
        .task {
            let monitor = NWPathMonitor()
            let stream = AsyncStream<String> { continuation in
                monitor.pathUpdateHandler = { path in
                    let kind = path.usesInterfaceType(.wifi) ? "Wi-Fi" :
                        (path.usesInterfaceType(.cellular) ? "Cellular" : "Other")
                    continuation.yield(path.status == .satisfied ? kind : "Offline")
                }
                monitor.start(queue: DispatchQueue(label: "waypoint.path"))
                continuation.onTermination = { _ in monitor.cancel() }
            }
            for await kind in stream {
                guard link != kind else { continue }
                let previous = link
                link = kind
                session.network = kind
                if !updates.installing && !previous.isEmpty && kind != "Offline" {
                    session.refreshConnection(pairing)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                #if WAYPOINT_PERSONAL || WAYPOINT_INTEGRATED
                updates.startIfReady(session: session, pairing: pairing)
                #endif
                if !updates.installing && updates.autoWindow == nil { session.checkClock(pairing) }
                do { try await Task.sleep(nanoseconds: 500_000_000) }
                catch { return }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showPlaces) {
            PlacesView()
        }
        .alert("Waypoint", isPresented: Binding(
            get: { session.lastError != nil },
            set: { if !$0 { session.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { session.lastError = nil }
        } message: {
            Text(session.lastError ?? "")
        }
    }
}

struct StatusBarView: View {
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.scenePhase) private var scenePhase

    @State private var tunnelConnected = LocalDevVPN.isConnected

    private enum Display {
        case notSpoofing
        case connectVPN
        case status(String)
    }

    private var display: Display {
        switch session.status {
        case .idle:
            if SessionVPN.shared.automatic { return .status(tunnelConnected ? "Local VPN connected" : "Ready • VPN starts with session") }
            return tunnelConnected ? .notSpoofing : .connectVPN
        case .connecting:
            return .status("Connecting…")
        case .active:
            return .status("Spoofing")
        case .reconnecting:
            return .status("Reconnecting…")
        case .dropped(let reason):
            return .status(reason.isEmpty ? "Disconnected" : "Disconnected — \(reason)")
        }
    }

    private var color: Color {
        switch display {
        case .notSpoofing:
            return Color.primary.opacity(0.55)
        case .connectVPN:
            return LocusTheme.statusWarn
        case .status:
            switch session.status {
            case .active: return LocusTheme.statusGood
            case .connecting, .reconnecting: return LocusTheme.statusWarn
            case .dropped: return LocusTheme.statusBad
            case .idle: return Color.primary.opacity(0.55)
            }
        }
    }

    private var title: String {
        switch display {
        case .notSpoofing: return "Not Spoofing"
        case .connectVPN: return "Connect local VPN"
        case .status(let text): return text
        }
    }

    var body: some View {
        Group {
            if case .connectVPN = display {
                Button(action: LocalDevVPN.openOrInstall) {
                    statusContent
                }
                .buttonStyle(.plain)
            } else {
                statusContent
            }
        }
        .onAppear { refreshTunnel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshTunnel() }
        }
        .onChange(of: session.status) { _, _ in
            refreshTunnel()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            // LocalDevVPN connection changes show up here even though we don’t own the VPN.
            refreshTunnel()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                refreshTunnel()
            }
        }
    }

    private var statusContent: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.7), radius: 4)

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Spacer(minLength: 8)

            if session.network == "Cellular" || session.network == "Offline" {
                Image(systemName: session.network == "Cellular" ? "antenna.radiowaves.left.and.right" : "wifi.slash")
                    .accessibilityLabel(Text(session.network))
            }
            if case .connectVPN = display {
                Image(systemName: "lock.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LocusTheme.accent)
            } else if case .active = session.status, let sim = session.simulated {
                Text(String(format: "%.4f, %.4f", sim.latitude, sim.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .locusGlass(.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func refreshTunnel() {
        tunnelConnected = LocalDevVPN.isConnected
    }
}

struct BottomControlsView: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Binding var showSettings: Bool
    @Binding var showPlaces: Bool

    @State private var timerSheet = false

    var body: some View {
        VStack(spacing: 10) {
            if session.joystickActive {
                JoystickPad { session.updateJoystick(vector: $0) }
                    .frame(width: 134, height: 134)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if session.playing {
                HStack {
                    ProgressView(value: session.progress).tint(LocusTheme.accent)
                    Button(session.paused ? "Resume" : "Pause") { session.paused.toggle() }
                }.padding(10).locusGlass(.regular, in: Capsule())
            }
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    icon("gearshape", "Settings") { showSettings = true }
                    icon("clock.arrow.circlepath", "History and bookmarks") { showPlaces = true }
                    icon("timer", "Automatic stop") { timerSheet = true }
                    icon("gamecontroller", "Joystick") {
                        if session.joystickActive { session.stopJoystick() }
                        else { session.startJoystick(pairing: pairing) }
                    }
                    Spacer(minLength: 0)
                    Menu {
                        ForEach(TravelMode.allCases) { mode in
                            Button { session.travelMode = mode } label: {
                                Label(mode.title, systemImage: mode.icon)
                            }
                        }
                    } label: {
                        Label(session.travelMode.title, systemImage: session.travelMode.icon)
                            .font(.subheadline.bold()).lineLimit(1)
                    }
                }
                if session.travelMode == .turbo {
                    DrivingSpeedSlider(mph: $session.turboMPH)
                }
                if let deadline = session.itinerary.stopAt {
                    HStack { Text("Automatic stop"); Spacer(); Text(deadline, style: .timer).monospacedDigit() }
                        .font(.caption)
                }
                if let trip = session.itinerary.trips.first {
                    HStack { Text("Next • " + trip.name).lineLimit(1); Spacer(); Text(trip.start, style: .relative) }
                        .font(.caption)
                }
                if let pin = session.pin {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.displayName(pin)).font(.headline).lineLimit(1)
                            Text(String(format: "%.6f, %.6f", pin.latitude, pin.longitude))
                                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        icon("bookmark", "Save pin") {
                            session.addFavorite(name: session.suggestedFavoriteName(for: pin), coordinate: pin)
                        }
                        icon("xmark", "Dismiss pin") { session.pin = nil }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .locusGlass(.regular, in: RoundedRectangle(cornerRadius: 24))
            HStack {
                Button {
                    guard let pin = session.pin else { return }
                    session.teleport(to: pin, pairing: pairing)
                } label: {
                    Label(session.isBusy ? "Connecting…" : "Teleport", systemImage: "scope")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                        .background(LinearGradient(colors: [.cyan, LocusTheme.accent], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.black)
                }.disabled(session.pin == nil || session.isBusy)
                if session.isSpoofing || session.simulated != nil || session.playing {
                    Button { session.stop(pairing: pairing) } label: {
                        Text("Stop").bold().padding(.horizontal, 18).frame(minHeight: 54)
                            .background(LocusTheme.danger, in: RoundedRectangle(cornerRadius: 18))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .sheet(isPresented: $timerSheet) {
            NavigationStack {
                Form {
                    Section("Automatic stop") {
                        Stepper(session.stopMinutes == 0 ? "Off" : "\(session.stopMinutes) min", value: $session.stopMinutes, in: 0...10080)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach([0] + updates.catalog.minutes, id: \.self) { minutes in
                                    Button(minutes == 0 ? "Off" : "\(minutes)m") { session.stopMinutes = minutes }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                        Text("Applies to new sessions and schedules. If iOS suspends the app, the stop request can be delayed. Verify your location in Maps.").font(.footnote)
                        Button(session.isSpoofing ? "Apply to current session" : "Done") {
                            if session.isSpoofing { session.armTimer() }
                            timerSheet = false
                        }
                    }
                }.navigationTitle("Timer")
            }.presentationDetents([.medium,.large])
        }
    }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 40, height: 42).contentShape(Rectangle())
        }.accessibilityLabel(Text(label))
    }
}

struct IconButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .locusGlass(.interactive, in: Circle())
        .foregroundStyle(.primary)
    }
}

struct DrivingSpeedSlider: View {
    @EnvironmentObject private var updates: WaypointUpdates
    @Binding var mph: Double

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text("Driving speed")
                Spacer()
                Menu {
                    ForEach(updates.catalog.speeds, id: \.self) { speed in
                        Button("\(speed.formatted()) mph") { mph = Double(speed) }
                    }
                } label: {
                    Label("\(Int(mph).formatted()) mph", systemImage: "chevron.down.circle")
                }
            }.font(.subheadline).monospacedDigit()
            Slider(value: $mph, in: 100...10000, step: 100)
                .accessibilityLabel("Driving speed")
                .accessibilityValue("\(Int(mph)) miles per hour")
            HStack {
                Text("100 mph")
                Spacer()
                Text("10,000 mph")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
