import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var pairing: PairingStore
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss

    @State private var showImporter = false
    @State private var showPairOnDevice = false
    @State private var showNameEasterEgg = false
    @State private var tunnelIP = TunnelConfig.targetIP
    @State private var localDevVPNInstalled = LocalDevVPN.isInstalled
    @Environment(\.scenePhase) private var scenePhase

    private var supportsOnDevicePairing: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                #if WAYPOINT_INTEGRATED
                Section("Waypoint One") {
                    Label("Built-in local VPN", systemImage: "lock.shield")
                    Text("Start a session to connect. Tap Stop to restore location and disconnect.").font(.footnote)
                }
                #else
                LoopbackControls()
                #endif
                UpdateControls()
                Section {
                    Label {
                        Text(pairing.hasPairingFile ? "RPPairing file installed" : "No pairing file")
                    } icon: {
                        Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(pairing.hasPairingFile ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }

                    if supportsOnDevicePairing {
                        Button {
                            showPairOnDevice = true
                        } label: {
                            Label("Pair on this iPhone", systemImage: "iphone.gen3.radiowaves.left.and.right")
                        }
                    }

                    Button("Import RPPairing file…") { showImporter = true }
                    Button("Paste RPPairing from clipboard") {
                        do {
                            try pairing.importPairingFromClipboard()
                        } catch {
                            session.lastError = error.localizedDescription
                        }
                    }
                    if pairing.hasPairingFile {
                        Button("Remove pairing file", role: .destructive) {
                            try? pairing.removePairing()
                        }
                    }
                } header: {
                    Text("Developer pairing")
                } footer: {
                    Text(supportsOnDevicePairing
                         ? "In iPhone Settings, open Privacy & Security → Developer Mode. Choose Locus and enter the six-digit code."
                         : "Import the Remote Pairing file from your computer. Keep it private.")
                }

                #if !WAYPOINT_INTEGRATED
                Section {
                    TextField("Device tunnel IP", text: $tunnelIP)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            TunnelConfig.setTargetIP(tunnelIP)
                        }
                    LabeledContent("Status") {
                        Text(LocalDevVPN.isConnected ? "Connected" : "Not connected")
                            .foregroundStyle(LocalDevVPN.isConnected ? LocusTheme.statusGood : LocusTheme.statusWarn)
                    }
                    LabeledContent("VPN route", value: LocalDevVPN.usesLoopback ? "WireGuard Loopback" : "Other or inactive")
                    Button("Save tunnel IP") {
                        TunnelConfig.setTargetIP(tunnelIP)
                    }
                    Button {
                        if localDevVPNInstalled {
                            LocalDevVPN.openInstalled()
                        } else {
                            LocalDevVPN.openAppStore()
                        }
                    } label: {
                        Label(
                            localDevVPNInstalled ? "Open LocalDevVPN" : "Loopback guide",
                            systemImage: localDevVPNInstalled ? "lock.shield.fill" : "arrow.down.app.fill"
                        )
                    }
                } header: {
                    Text("Tunnel")
                } footer: {
                    Text("Use WireGuard Loopback with 10.7.0.1. Close other loopback helpers before teleporting.")
                }

                Section("Cellular start • Experimental") {
                    Text("With Loopback on, select a pin while online. Briefly turn off Cellular Data, tap Teleport, then turn data back on even if it fails.")
                    Text("Optional shortcut for starting a session with data on initially")
                    Text("1. Set Cellular Data Off\n2. Wait 3 seconds\n3. Teleport to Selected Pin\n4. Set Cellular Data On")
                    Text("If interrupted, restore data manually. Use Wi-Fi if the tunnel stays unavailable.").foregroundStyle(.secondary)
                }

                #endif
                Section("Privacy") {
                    Text("Favorites, recents and scheduled trips are stored locally. Map search and road directions use Apple services.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("About") {
                    Link("Source code and licenses", destination: URL(string: "https://github.com/adam-nabi/Waypoint")!)
                    LabeledContent("Version", value: appVersion)
                    LabeledContent("Engine", value: "idevice DVT location simulation")
                    Text("Waypoint includes Locus (MIT) and SideStore EMProxy (AGPLv3).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        showNameEasterEgg = true
                    } label: {
                        Text("locus, n. — a place. From the Latin for where you are.")
                            .font(.footnote.italic())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        TunnelConfig.setTargetIP(tunnelIP)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showImporter) {
            PairingDocumentPicker(
                onPick: { url in
                    showImporter = false
                    do {
                        try pairing.importPairing(from: url)
                    } catch {
                        session.lastError = error.localizedDescription
                    }
                },
                onCancel: { showImporter = false }
            )
            .ignoresSafeArea()
        }
            .sheet(isPresented: $showPairOnDevice) {
                PairOnDeviceView()
                    .environmentObject(pairing)
            }
            .fullScreenCover(isPresented: $showNameEasterEgg) {
                LocusEasterEggView()
            }
            .onAppear {
                localDevVPNInstalled = LocalDevVPN.isInstalled
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    localDevVPNInstalled = LocalDevVPN.isInstalled
                }
            }
        }
    }
}

struct PlacesView: View {
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var pairing: PairingStore
    @Environment(\.dismiss) private var dismiss

    @State private var placeToRename: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Favorites") {
                    if session.favorites.isEmpty {
                        Text("Star a pin from the map to save it.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.favorites) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeFavorite(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                                Button {
                                    placeToRename = place
                                    renameText = place.name
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(.gray)
                            }
                    }
                }

                Section("Recents") {
                    if session.recents.isEmpty {
                        Text("Teleports show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.recents) { place in
                        placeButton(place)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeRecent(place)
                                } label: {
                                    Label("Delete", systemImage: "trash.fill")
                                }
                            }
                    }
                }
            }
            .navigationTitle("Places")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename Favorite", isPresented: Binding(
                get: { placeToRename != nil },
                set: { if !$0 { placeToRename = nil } }
            )) {
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) {
                    placeToRename = nil
                }
                Button("Save") {
                    if let place = placeToRename {
                        session.renameFavorite(place, to: renameText)
                    }
                    placeToRename = nil
                }
            } message: {
                Text("Choose a name you’ll recognize later.")
            }
        }
    }

    private func placeButton(_ place: SavedPlace) -> some View {
        Button {
            session.teleport(to: place.coordinate, pairing: pairing)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).foregroundStyle(.primary)
                Text(String(format: "%.5f, %.5f", place.latitude, place.longitude))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct UpdateControls: View {
    @State private var reviewUpdate = false
    @EnvironmentObject private var session: SpoofSession
    @EnvironmentObject private var updates: WaypointUpdates
    @AppStorage("waypoint.updateChecks") private var automatic = true

    var body: some View {
        Section {
            Toggle("Automatic downloads", isOn: $automatic)
                .onChange(of: automatic) { _, enabled in
                    updates.scheduleRefresh()
                    if enabled { Task { await updates.check(force: true) } }
                    else { updates.showBanner = false }
                }
            LabeledContent("Live presets", value: updates.catalog.revision == 0 ? "Built in" : "Revision " + String(updates.catalog.revision))
            Text("Speed and timer presets and route templates refresh while the map is open.").font(.footnote)
            if !updates.catalogNote.isEmpty { Text(updates.catalogNote).font(.footnote) }
            Text(updates.note).font(.footnote)
            if !updates.scheduleNote.isEmpty { Text(updates.scheduleNote).font(.footnote) }
            Button(updates.checking ? "Checking…" : "Software update") { reviewUpdate = true }
                .disabled(updates.checking || updates.refreshingCatalog)
                .fullScreenCover(isPresented: $reviewUpdate) { WaypointUpdateScreen() }
            #if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
            InstallationTrial()
            #endif
            if updates.canRestore {
                Button("Restore previous presets and pause downloads") {
                    automatic = false
                    updates.restorePrevious()
                }.disabled(updates.refreshingCatalog || updates.checking)
            }
            if let package = updates.package {
                DisclosureGroup("Manual installation options") {
                #if WAYPOINT_INTEGRATED
                Text("Send this build to the person who signed Waypoint One. Both the app and VPN extension need signing.").font(.footnote)
                #else
                Button("Update with siboot") { updates.install(session) }
                    .disabled(session.status != .idle || session.isBusy || updates.checking)
                Button("Copy terminal command") { updates.copyCommand() }
                Text("Stop any session first. On Wi-Fi with Loopback on, siboot fetches this version again for signing. Use the same account.").font(.footnote)
                #endif
                ShareLink(item: package) { Label("Save or share verified IPA", systemImage: "square.and.arrow.up") }
            }
            }
            Link("Setup and scheduled updates", destination: WaypointUpdates.guide)
            ShareLink(item: WaypointUpdates.guide) { Label("Share Waypoint", systemImage: "person.badge.plus") }
        } header: { Text("Updates") } footer: {
            Text("Presets refresh every five minutes while open. App builds require signing. iOS schedules background checks. Downloads can use cellular data.")
        }
    }
}

struct LoopbackControls: View {
    @AppStorage("waypoint.loopbackShortcuts") private var automatic = false

    var body: some View {
        Section("Session VPN") {
            Toggle("Use my Loopback shortcuts", isOn: $automatic)
            DisclosureGroup("Set up automatic connection") {
                Text("In Shortcuts, create two shortcuts with these exact names. In each, add Set VPN and then Open App → Waypoint.")
                Text("Waypoint On").bold()
                Text("Set VPN → Connect → Loopback")
                Text("Waypoint Off").bold()
                Text("Set VPN → Disconnect → Loopback")
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            }
            Text("Turn on after setup. Start with Loopback off. Stop ends a connection Waypoint started. If a timer ends in the background, reopen Waypoint to finish disconnecting.").font(.footnote)
        }
    }
}
