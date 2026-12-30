import CoreLocation
import SwiftUI

struct RoutePlannerSheet: View {
    @Binding var start: CLLocationCoordinate2D?
    @Binding var end: CLLocationCoordinate2D?
    @Binding var isRouting: Bool
    let path: [CLLocationCoordinate2D]
    @State private var departure = Date().addingTimeInterval(300)
    @State private var name = ""
    @State private var issue = ""
    @State private var scheduleIssue = ""
    var onDirect: ([CLLocationCoordinate2D]) -> Void
    var onBuild: () -> Void
    var onPlay: () -> Void
    var onImportGPX: () -> Void
    var onExportGPX: () -> Void
    var onUseDrawn: () -> Void

    @EnvironmentObject private var updates: WaypointUpdates
    @EnvironmentObject private var session: SpoofSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !updates.catalog.routes.isEmpty {
                    Section {
                        Menu {
                            ForEach(updates.catalog.routes, id: \.name) { route in
                                Button(route.name) {
                                    let coords = route.path().map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                                    guard coords.count >= 2 else { return }
                                    start = coords.first
                                    end = coords.last
                                    onDirect(coords)
                                    issue = ""
                                }
                            }
                        } label: {
                            Label("Load route template", systemImage: "map")
                        }.disabled(isRouting)
                    }
                }
                Section("Point to point") {
                    Button("Use current pin / spoof as start") {
                        start = session.pin ?? session.simulated
                    }
                    Button("Use current pin as end") {
                        end = session.pin
                    }
                    LabeledContent("Start") {
                        Text(coordText(start)).font(.caption.monospaced())
                    }
                    LabeledContent("End") {
                        Text(coordText(end)).font(.caption.monospaced())
                    }
                    Button {
                        guard let a = start ?? session.simulated, let b = end ?? session.pin else {
                            issue = "Select a start pin, then choose a destination on the map."
                            return
                        }
                        let points = Itinerary.direct(from: .init(lat: a.latitude, lon: a.longitude),
                                                      to: .init(lat: b.latitude, lon: b.longitude))
                        guard points.count > 1 else {
                            issue = "Choose two different points."
                            return
                        }
                        start = a
                        end = b
                        issue = ""
                        onDirect(points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                    } label: {
                        Label("Build direct route", systemImage: "arrow.up.right")
                    }.disabled(isRouting)
                    if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
                    Button {
                        issue = ""
                        onBuild()
                    } label: {
                        if isRouting {
                            ProgressView()
                        } else {
                            Label("Build walk/drive route on roads", systemImage: "road.lanes")
                        }
                    }
                    .disabled(isRouting)
                }

                Section("Playback") {
                    Picker("Travel", selection: $session.travelMode) {
                        ForEach(TravelMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }
                    if session.travelMode == .turbo {
                        DrivingSpeedSlider(mph: $session.turboMPH)
                    } else {
                        HStack {
                            Slider(value: $session.speedMultiplier, in: 0.25...3, step: 0.05)
                            Text(String(format: "%.1f km/h", session.travelMode.baseSpeed * session.speedMultiplier * 3.6))
                                .monospacedDigit()
                        }
                    }
                    LabeledContent("Route points", value: String(path.count))
                    Button(action: onPlay) {
                        Label("Follow route", systemImage: "play.fill")
                    }.disabled(path.count < 2 || isRouting)
                }
                Section("Schedule") {
                    TextField("Route name", text: $name)
                    DatePicker("Start", selection: $departure, in: Date()...)
                    Button("Schedule route") {
                        let trip = Trip(name: name.isEmpty ? session.travelMode.title : name,
                                        mode: session.travelMode.rawValue,
                                        path: path.map { Trip.Point(lat: $0.latitude, lon: $0.longitude) },
                                        start: departure, stopMinutes: session.stopMinutes,
                                        speed: session.speedMultiplier,
                                        turboMPH: session.travelMode == .turbo ? session.turboMPH : nil)
                        if session.itinerary.add(trip, now: Date()) {
                            scheduleIssue = ""
                            name = ""
                            departure = departure.addingTimeInterval(3600)
                        } else {
                            scheduleIssue = "Choose a unique future time and a valid route."
                        }
                    }.disabled(path.count < 2 || isRouting)
                    if !scheduleIssue.isEmpty { Text(scheduleIssue).foregroundStyle(.orange) }
                    ForEach(session.itinerary.trips) { trip in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(trip.name)
                                Text(trip.start, style: .date).font(.caption)
                                Text(trip.start, style: .time).font(.caption)
                                Text(trip.stopMinutes > 0 ? "Stop in \(trip.stopMinutes) min" : "No timer").font(.caption)
                            }
                            Spacer()
                            Button("Cancel", role: .destructive) { session.itinerary.remove(trip.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                    Text("Keep Waypoint running with the tunnel connected. Each start replaces the current route and timer. Starts over a minute late are skipped.").font(.footnote)
                }
                Section("Draw / GPX") {
                    Button {
                        onUseDrawn()
                    } label: {
                        Label("Use drawn path from map", systemImage: "pencil.tip")
                    }
                    Button(action: onImportGPX) {
                        Label("Import GPX", systemImage: "square.and.arrow.down")
                    }
                    Button(action: onExportGPX) {
                        Label("Export GPX", systemImage: "square.and.arrow.up")
                    }
                }

                Section {
                    Text("Direct routes cross water and terrain without roads. On roads, walking and running use footpaths. Cycling and driving use car directions. Draw a path or load GPX for a specific bike route.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Routes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func coordText(_ c: CLLocationCoordinate2D?) -> String {
        guard let c else { return "—" }
        return String(format: "%.5f, %.5f", c.latitude, c.longitude)
    }
}
