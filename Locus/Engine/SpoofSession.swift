import CoreLocation
import Foundation
import MapKit
import UIKit
import UserNotifications

enum TravelMode: String, CaseIterable, Identifiable {
    case walk, run, cycle, drive, turbo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walk: return "Walk"
        case .run: return "Run"
        case .cycle: return "Cycle"
        case .drive: return "Drive"
        case .turbo: return "High-speed drive"
        }
    }

    var icon: String {
        switch self {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle: return "bicycle"
        case .drive: return "car.fill"
        case .turbo: return "bolt.car.fill"
        }
    }

    /// Base meters per second before natural variation.
    var baseSpeed: CLLocationSpeed {
        switch self {
        case .walk: return 1.4
        case .run: return 3.3
        case .cycle: return 6.5
        case .drive: return 13.4
        case .turbo: return 447.04
        }
    }

    var mkTransportType: MKDirectionsTransportType {
        switch self {
        case .walk, .run: return .walking
        case .cycle, .drive, .turbo: return .automobile
        }
    }
}

enum SpoofStatus: Equatable {
    case idle
    case connecting
    case active
    case reconnecting
    case dropped(String)

    var label: String {
        switch self {
        case .idle: return "Not Spoofing"
        case .connecting: return "Starting…"
        case .active: return "Spoofing"
        case .reconnecting: return "Reconnecting…"
        case .dropped: return "Interrupted"
        }
    }

    var isDropped: Bool {
        if case .dropped = self { return true }
        return false
    }
}

@MainActor
final class SpoofSession: ObservableObject {
    @Published var status: SpoofStatus = .idle
    @Published var pin: CLLocationCoordinate2D?
    @Published var simulated: CLLocationCoordinate2D?
    @Published var travelMode: TravelMode = .walk
    @Published var mapStyleIndex: Int = 0
    @Published var lastError: String?
    @Published var isBusy = false
    @Published var joystickActive = false

    @Published var favorites: [SavedPlace] = []
    @Published var recents: [SavedPlace] = []

    private var resendTimer: Timer?
    private var healthTimer: Timer?
    private var joystickTimer: Timer?
    @Published var itinerary = (UserDefaults.standard.data(forKey: "waypoint.queue").flatMap {
        try? JSONDecoder().decode(Itinerary.self, from: $0)
    } ?? Itinerary()) {
        didSet {
            if let data = try? JSONEncoder().encode(itinerary) {
                UserDefaults.standard.set(data, forKey: "waypoint.queue")
            }
        }
    }
    @Published var network = ""
    @Published var speedMultiplier = 1.0
    @Published var turboMPH = 1000.0

    var playbackSpeed: Double {
        travelMode == .turbo ? turboMPH * 0.44704 : max(0.1, travelMode.baseSpeed * speedMultiplier)
    }
    @Published var paused = false
    @Published var playing = false
    @Published var progress = 0.0
    @Published var stopMinutes = 0
    private var generation = UUID()
    private var routeTask: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var joystickVector: CGVector = .zero
    private let locationKeeper = BackgroundKeepAlive()

    private let favoritesKey = "locus.favorites"
    private let recentsKey = "locus.recents"

    init() {
        favorites = SavedPlace.load(key: favoritesKey)
        recents = SavedPlace.load(key: recentsKey)
    }

    var isSpoofing: Bool {
        if case .active = status { return true }
        if case .reconnecting = status { return true }
        return false
    }

    func displayName(_ pin: CLLocationCoordinate2D) -> String {
        let title = suggestedFavoriteName(for: pin)
        return title == Self.coordinateLabel(pin) ? "Dropped pin" : title
    }

    func connectSelectedPin(_ pairing: PairingStore) async -> Bool {
        guard !isBusy, !playing, !joystickActive else { return false }
        guard let target = pin, CLLocationCoordinate2DIsValid(target) else {
            lastError = "Select a pin in Waypoint before running the shortcut."
            return false
        }
        guard simulated == nil else {
            lastError = "A session already exists. Use Teleport in Waypoint to move it."
            return false
        }
        guard pairing.hasPairingFile else {
            lastError = "Pair this iPhone in Waypoint settings first."
            return false
        }
        teleport(to: target, pairing: pairing)
        for _ in 0..<400 {
            if !isBusy { return status == .active }
            do { try await Task.sleep(nanoseconds: 100_000_000) }
            catch { return false }
        }
        return false
    }

    func refreshConnection(_ pairing: PairingStore) {
        guard !isBusy, healthTimer != nil, let current = simulated, pairing.hasPairingFile else { return }
        if let deadline = itinerary.stopAt, deadline <= Date() {
            stop(pairing: pairing)
            return
        }
        // Let the local socket survive path changes. The regular resend checks it.
        if status == .active && LocationEngine.isSessionActive { return }
        status = .reconnecting
        apply(current, pairing: pairing, markRecent: false)
    }

    func armTimer() {
        itinerary.stopAt = stopMinutes > 0 ? Date().addingTimeInterval(Double(stopMinutes)*60) : nil
    }

    func checkClock(_ pairing: PairingStore) {
        guard !isBusy else { return }
        let now = Date()
        switch itinerary.next(now: now) {
        case .wait: return
        case .stop:
            stop(pairing: pairing)
            return
        case .missed(let id):
            itinerary.remove(id)
            lastError = "Missed a scheduled start by over a minute. The route was skipped."
        case .start(let id):
            guard let trip = itinerary.trips.first, trip.id == id else { return }
            itinerary.remove(id)
            guard pairing.hasPairingFile, trip.valid, let mode = TravelMode(rawValue: trip.mode) else {
                lastError = "Could not start the route. Check pairing and route data."
                return
            }
            travelMode = mode
            speedMultiplier = trip.speed
            if mode == .turbo { turboMPH = trip.turboMPH ?? 1000 }
            stopMinutes = trip.stopMinutes
            followRoute(trip.path.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }, pairing: pairing)
        }
    }

    func cancelPlayback() {
        generation = UUID()
        routeTask?.cancel()
        routeTask = nil
        playing = false
        paused = false
    }

    private var startingWithVPN = false

    private func prepareVPN(_ resume: @escaping () -> Void) -> Bool {
        guard !startingWithVPN, simulated == nil, SessionVPN.shared.automatic else { return false }
        isBusy = true
        status = .connecting
        lastError = nil
        Task {
            do {
                try await SessionVPN.shared.connect()
                isBusy = false
                status = .idle
                startingWithVPN = true
                resume()
                startingWithVPN = false
                if !isBusy && simulated == nil { SessionVPN.shared.disconnect() }
            } catch {
                isBusy = false
                status = .idle
                lastError = error.localizedDescription
                SessionVPN.shared.disconnect()
            }
        }
        return true
    }

    func teleport(to coordinate: CLLocationCoordinate2D, pairing: PairingStore) {
        guard !isBusy, CLLocationCoordinate2DIsValid(coordinate) else { return }
        guard pairing.hasPairingFile else {
            lastError = "Import an RPPairing file in Settings first."
            return
        }
        if prepareVPN({ self.teleport(to: coordinate, pairing: pairing) }) { return }
        cancelPlayback()
        stopJoystick()
        pin = coordinate
        if simulated == nil {
            let path = pairing.pairingPath
            let ip = TunnelConfig.targetIP
            isBusy = true
            status = .connecting
            lastError = nil
            Task {
                let outcome = await Task.detached(priority: .userInitiated) {
                    LocationEngine.connect(latitude: coordinate.latitude, longitude: coordinate.longitude, pairingPath: path, deviceIP: ip)
                }.value
                self.finish(outcome, coordinate: coordinate, pairing: pairing, markRecent: true)
                if self.isSpoofing { self.armTimer() }
            }
            return
        }
        apply(coordinate, pairing: pairing, markRecent: true)
        if isSpoofing { armTimer() }
    }

    func stop(pairing: PairingStore, keepTunnelForUpgrade: Bool = false) {
        itinerary.stopAt = nil
        cancelPlayback()
        stopJoystick()
        stopResend()
        stopHealth()
        isBusy = true
        let result = LocationEngine.clear()
        if !keepTunnelForUpgrade { SessionVPN.shared.disconnect() }
        isBusy = false
        switch result {
        case .success:
            simulated = nil
            status = .idle
            endBackground()
            // Keep location updates running so the map puck / locate button
            // can return to the real GPS fix (not the leftover pin).
            locationKeeper.start()
        case .failure(let error):
            lastError = error.localizedDescription
            status = .dropped(error.localizedDescription)
            postDropNotification(error.localizedDescription)
        }
    }

    /// Best-known real device coordinate (not the teleport pin).
    var realCoordinate: CLLocationCoordinate2D? {
        locationKeeper.lastKnownCoordinate
    }

    /// Start lightweight GPS updates for the map puck / locate button.
    func startLocationUpdates() {
        locationKeeper.start()
    }

    func startJoystick(pairing: PairingStore) {
        guard !isBusy else { return }
        guard pairing.hasPairingFile else {
            lastError = "Import an RPPairing file in Settings first."
            return
        }
        let start = simulated ?? pin ?? locationKeeper.lastKnownCoordinate
        guard let start else {
            lastError = "Drop a pin or teleport somewhere before using the joystick."
            return
        }
        if prepareVPN({ self.startJoystick(pairing: pairing) }) { return }
        cancelPlayback()
        if simulated == nil {
            apply(start, pairing: pairing, markRecent: false)
            guard isSpoofing else { return }
            armTimer()
        }
        joystickActive = true
        joystickTimer?.invalidate()
        joystickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickJoystick(pairing: pairing)
            }
        }
    }

    func updateJoystick(vector: CGVector) {
        joystickVector = vector
    }

    func stopJoystick() {
        joystickActive = false
        joystickVector = .zero
        joystickTimer?.invalidate()
        joystickTimer = nil
    }

    func followRoute(_ coordinates: [CLLocationCoordinate2D], pairing: PairingStore) {
        guard !isBusy else { return }
        guard pairing.hasPairingFile, coordinates.count >= 2,
              coordinates.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else {
            lastError = "Check pairing and select at least two valid points."
            return
        }
        if prepareVPN({ self.followRoute(coordinates, pairing: pairing) }) { return }
        cancelPlayback()
        stopJoystick()
        let token = generation
        playing = true
        progress = 0
        apply(coordinates[0], pairing: pairing, markRecent: true)
        guard isSpoofing else { playing = false; return }
        armTimer()
        routeTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == token { self.playing = false } }
            // Advance by elapsed time along the polyline, carrying unused distance
            // across vertices so dense GPX tracks do not throttle fast playback.
            var index = 0
            var along = 0.0
            func length(_ i: Int) -> Double {
                let a = coordinates[i], b = coordinates[i+1]
                return CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            }
            var distance = length(index)
            var last = ProcessInfo.processInfo.systemUptime
            while index < coordinates.count - 1 {
                let speed = self.playbackSpeed
                let delay = min(0.5, max(0.05, min(6, distance - along) / speed))
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
                catch { return }
                guard !Task.isCancelled, self.generation == token else { return }
                if let end = self.itinerary.stopAt, end <= Date() {
                    self.stop(pairing: pairing)
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                // Avoid jumping forward after suspension or a long connection stall.
                let elapsed = min(1.0, max(0, now - last))
                last = now
                if self.paused { continue }
                along += speed * elapsed
                while along >= distance {
                    along -= distance
                    index += 1
                    if index == coordinates.count - 1 { break }
                    distance = length(index)
                }
                let coord: CLLocationCoordinate2D
                let fraction: Double
                if index == coordinates.count - 1 {
                    coord = coordinates[index]
                    fraction = 1
                } else {
                    let a = coordinates[index], b = coordinates[index+1]
                    let t = along / distance
                    coord = CLLocationCoordinate2D(
                        latitude: a.latitude + (b.latitude - a.latitude) * t,
                        longitude: Itinerary.longitude(a.longitude, b.longitude, fraction: t))
                    fraction = (Double(index) + t) / Double(coordinates.count - 1)
                }
                self.apply(coord, pairing: pairing, markRecent: false)
                guard self.isSpoofing else { return }
                self.progress = fraction
            }
        }
    }

    func addFavorite(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        // Don't let a generic star overwrite a named favorite for the same spot.
        if let existing = favorites.first(where: { $0.id == place.id }),
           Self.isGenericFavoriteName(place.name),
           !Self.isGenericFavoriteName(existing.name) {
            return
        }
        favorites.removeAll { $0.id == place.id }
        favorites.insert(place, at: 0)
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func renameFavorite(_ place: SavedPlace, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = favorites.firstIndex(where: { $0.id == place.id }) else { return }
        favorites[index].name = trimmed
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeFavorite(_ place: SavedPlace) {
        favorites.removeAll { $0.id == place.id }
        SavedPlace.save(favorites, key: favoritesKey)
    }

    func removeRecent(_ place: SavedPlace) {
        recents.removeAll { $0.id == place.id }
        SavedPlace.save(recents, key: recentsKey)
    }

    /// Best display name for starring the current pin (search title, matching recent, etc.).
    func suggestedFavoriteName(for coordinate: CLLocationCoordinate2D, fallback: String? = nil) -> String {
        if let fallback, !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let favorite = favorites.first(where: { $0.id == SavedPlace(name: "", latitude: coordinate.latitude, longitude: coordinate.longitude).id }),
           !Self.isGenericFavoriteName(favorite.name) {
            return favorite.name
        }
        if let recent = recents.first(where: {
            abs($0.latitude - coordinate.latitude) < 0.00015 && abs($0.longitude - coordinate.longitude) < 0.00015
        }), !Self.isGenericFavoriteName(recent.name) {
            return recent.name
        }
        return Self.coordinateLabel(coordinate)
    }

    private static func coordinateLabel(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
    }

    private static func isGenericFavoriteName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "Favorite" { return true }
        // Coordinate-looking labels from older teleports.
        let parts = trimmed.split(separator: ",")
        if parts.count == 2,
           Double(parts[0].trimmingCharacters(in: .whitespaces)) != nil,
           Double(parts[1].trimmingCharacters(in: .whitespaces)) != nil {
            return true
        }
        return false
    }

    private func apply(_ coordinate: CLLocationCoordinate2D, pairing: PairingStore, markRecent: Bool) {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        if status == .idle || status.isDropped {
            status = .connecting
        }
        isBusy = true
        let result = LocationEngine.set(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            pairingPath: pairing.pairingPath,
            deviceIP: TunnelConfig.targetIP
        )
        finish(result, coordinate: coordinate, pairing: pairing, markRecent: markRecent)
    }

    private func finish<E: Error>(_ result: Result<Void, E>, coordinate: CLLocationCoordinate2D, pairing: PairingStore, markRecent: Bool) {
        isBusy = false
        switch result {
        case .success:
            let followPin = pin == nil || (pin?.latitude == simulated?.latitude && pin?.longitude == simulated?.longitude)
            simulated = coordinate
            if followPin || markRecent { pin = coordinate }
            status = .active
            lastError = nil
            beginBackground()
            locationKeeper.start()
            startResend(pairing: pairing)
            startHealth(pairing: pairing)
            if markRecent {
                pushRecent(coordinate)
            }
        case .failure(let error):
            lastError = error.localizedDescription
            if simulated != nil {
                status = .dropped(error.localizedDescription)
                postDropNotification(error.localizedDescription)
            } else {
                SessionVPN.shared.disconnect()
                status = .idle
            }
        }
    }

    private func tickJoystick(pairing: PairingStore) {
        guard joystickActive, let current = simulated else { return }
        if let deadline = itinerary.stopAt, deadline <= Date() {
            stop(pairing: pairing)
            return
        }
        let magnitude = hypot(joystickVector.dx, joystickVector.dy)
        guard magnitude > 0.08 else { return }
        let nx = joystickVector.dx / magnitude
        let ny = -joystickVector.dy / magnitude
        let speed = playbackSpeed * min(1.0, magnitude) * (travelMode == .turbo ? 1 : Double.random(in: 0.9...1.1))
        let dt = 0.25
        let meters = speed * dt
        let next = offset(coordinate: current, eastMeters: nx * meters, northMeters: ny * meters)
        apply(next, pairing: pairing, markRecent: false)
    }

    private func startResend(pairing: PairingStore) {
        resendTimer?.invalidate()
        resendTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sim = self.simulated, self.healthTimer != nil else { return }
                if let end = self.itinerary.stopAt, end <= Date() {
                    self.stop(pairing: pairing)
                    return
                }
                let sent = LocationEngine.set(
                    latitude: sim.latitude,
                    longitude: sim.longitude,
                    pairingPath: pairing.pairingPath,
                    deviceIP: TunnelConfig.targetIP
                )
                if case .failure(let error) = sent {
                    self.status = .dropped(error.localizedDescription)
                    self.postDropNotification(error.localizedDescription)
                }
            }
        }
    }

    private func stopResend() {
        resendTimer?.invalidate()
        resendTimer = nil
    }

    private func startHealth(pairing: PairingStore) {
        healthTimer?.invalidate()
        healthTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sim = self.simulated, self.healthTimer != nil else { return }
                if let end = self.itinerary.stopAt, end <= Date() {
                    self.stop(pairing: pairing)
                    return
                }
                if case .dropped = self.status {
                    self.status = .reconnecting
                    self.apply(sim, pairing: pairing, markRecent: false)
                } else if !LocationEngine.isSessionActive, self.isSpoofing {
                    self.status = .reconnecting
                    self.apply(sim, pairing: pairing, markRecent: false)
                }
            }
        }
    }

    private func stopHealth() {
        healthTimer?.invalidate()
        healthTimer = nil
    }

    private func pushRecent(_ coordinate: CLLocationCoordinate2D) {
        pushNamedRecent(
            name: suggestedFavoriteName(for: coordinate),
            coordinate: coordinate
        )
    }

    func pushNamedRecent(name: String, coordinate: CLLocationCoordinate2D) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = SavedPlace(
            name: trimmed.isEmpty ? Self.coordinateLabel(coordinate) : trimmed,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        recents.removeAll {
            abs($0.latitude - place.latitude) < 0.00015 && abs($0.longitude - place.longitude) < 0.00015
        }
        recents.insert(place, at: 0)

        SavedPlace.save(recents, key: recentsKey)
    }

    private func beginBackground() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.endBackground()
        }
    }

    private func endBackground() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func postDropNotification(_ message: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = "Waypoint connection lost"
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func offset(coordinate: CLLocationCoordinate2D, eastMeters: Double, northMeters: Double) -> CLLocationCoordinate2D {
        let earth = 6378137.0
        let dLat = northMeters / earth * (180 / .pi)
        let dLon = eastMeters / (earth * cos(coordinate.latitude * .pi / 180)) * (180 / .pi)
        return CLLocationCoordinate2D(latitude: coordinate.latitude + dLat, longitude: coordinate.longitude + dLon)
    }
}
