import Foundation

struct Trip: Codable, Identifiable {
    struct Point: Codable {
        let lat: Double
        let lon: Double
        var valid: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) }
    }
    var id = UUID()
    let name: String
    let mode: String
    let path: [Point]
    let start: Date
    let stopMinutes: Int
    let speed: Double

    var turboMPH: Double? = nil

    var valid: Bool {
        (turboMPH.map { (100...10000).contains($0) } ?? true) &&
        path.count >= 2 && path.allSatisfy { $0.valid } && speed > 0 &&
        speed.isFinite && stopMinutes >= 0
    }
}

struct Itinerary: Codable {
    private(set) var trips: [Trip] = []
    var stopAt: Date?
    enum Action: Equatable { case wait, stop, start(UUID), missed(UUID) }

    mutating func add(_ trip: Trip, now: Date) -> Bool {
        guard trip.valid, trip.start > now, !trips.contains(where: {
            abs($0.start.timeIntervalSince(trip.start)) < 1
        }) else { return false }
        trips.append(trip)
        trips.sort { $0.start < $1.start }
        return true
    }

    mutating func remove(_ id: UUID) { trips.removeAll { $0.id == id } }

    func next(now: Date) -> Action {
        if let stopAt, now >= stopAt { return .stop }
        guard let trip = trips.first, now >= trip.start else { return .wait }
        return now.timeIntervalSince(trip.start) > 60 ? .missed(trip.id) : .start(trip.id)
    }

    static func longitude(_ start: Double, _ end: Double, fraction: Double) -> Double {
        let delta = (end - start + 540).truncatingRemainder(dividingBy: 360) - 180
        return (start + delta * fraction + 540).truncatingRemainder(dividingBy: 360) - 180
    }
}

// Classify only known markers. Never present or persist pairing record contents.
struct TunnelFailure {
    let hint: String
    let retry: Bool

    init(_ detail: String) {
        let text = detail.lowercased()
        let timeout = text.contains("timeout") || text.contains("timed out")
        retry = timeout || (text.contains("connect:") && (text.contains("refused") || text.contains("unreachable") || text.contains("network is down")))
        if text.contains("tls tunnel:") {
            hint = "Pairing succeeded. The second connection " + (timeout ? "timed out." : "failed.") + " Restart the iPhone, turn Loopback back on and retry on Wi-Fi."
        } else if text.contains("connect:") {
            hint = "The pairing service " + (timeout ? "timed out." : "was unreachable.") + " Check Loopback and Local Network permission. On cellular, try turning Cellular Data off briefly, tapping Teleport, then turning data back on even if it fails."
        } else if text.contains("pair-verify") || text.contains("pair verify") || text.contains("not paired") {
            hint = "Pair verification failed. Use Pair on this iPhone in Waypoint settings."
        } else if text.contains("permission denied") || text.contains("operation not permitted") {
            hint = "Access denied. Check Waypoint in Settings → Privacy & Security → Local Network."
        } else if timeout {
            hint = "Developer service timed out. Check Developer Mode and retry on Wi-Fi."
        } else {
            hint = "Developer service returned an internal error. Check Developer Mode and the saved pairing in Waypoint settings."
        }
    }
}

struct WaypointFeed: Decodable {
    static let base = "https://github.com/adam-nabi/Waypoint"
    #if WAYPOINT_INTEGRATED
    static let source = base + "/releases/latest/download/one.json"
    static let filename = "WaypointOne.ipa"
    #else
    static let source = base + "/releases/latest/download/source.json"
    static let filename = "Waypoint.ipa"
    #endif
    struct Release: Decodable {
        let version, downloadURL, sha256: String
        let size: Int
        var valid: Bool {
            version.range(of: #"^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$"#, options: .regularExpression) != nil &&
            version.allSatisfy { "0123456789.".contains($0) } &&
            downloadURL == WaypointFeed.base + "/releases/download/v" + version + "/" + WaypointFeed.filename &&
            sha256.utf8.count == 64 && sha256.allSatisfy { "0123456789abcdef".contains($0) } &&
            (1...50_000_000).contains(size)
        }
        var installerURL: URL? {
            guard valid, WaypointFeed.filename == "Waypoint.ipa" else { return nil }
            let command = "siboot install " + downloadURL
            guard let encoded = command.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
            return URL(string: "ashellmini:" + encoded)
        }
    }
    struct Entry: Decodable { let bundleIdentifier: String; let versions: [Release] }
    let apps: [Entry]
    func update(from current: String) throws -> Release? {
        guard let latest = apps.first(where: { $0.bundleIdentifier == "app.waypoint.gpsstudio" })?.versions.first,
              latest.valid else { throw URLError(.badServerResponse) }
        return latest.version.compare(current, options: .numeric) == .orderedDescending ? latest : nil
    }
}

// Local great-circle samples keep playback and GPX export independent of road data.
extension Itinerary {
    static func direct(from start: Trip.Point, to end: Trip.Point) -> [Trip.Point] {
        guard start.valid, end.valid else { return [] }
        let rad = Double.pi / 180
        let a = start.lat * rad, b = end.lat * rad
        let delta = (end.lon - start.lon) * rad
        let east = sin(delta) * cos(b)
        let north = cos(a) * sin(b) - sin(a) * cos(b) * cos(delta)
        let dot = sin(a) * sin(b) + cos(a) * cos(b) * cos(delta)
        let angle = atan2(hypot(east, north), dot)
        guard angle > 1e-12 else { return [] }
        let heading = hypot(east, north) < 1e-14 ? Double.pi / 2 : atan2(east, north)
        let count = max(1, Int(ceil(angle * 6371000 / 5000)))
        var result = [start]
        for i in 1..<count {
            let arc = angle * Double(i) / Double(count)
            let up = sin(a) * cos(arc) + cos(a) * sin(arc) * cos(heading)
            let x = cos(a) * cos(arc) - sin(a) * sin(arc) * cos(heading)
            let y = sin(arc) * sin(heading)
            let lat = atan2(up, hypot(x,y)) / rad
            let lon = (start.lon + atan2(y,x) / rad + 540).truncatingRemainder(dividingBy: 360) - 180
            result.append(.init(lat: lat, lon: lon))
        }
        result.append(end)
        return result
    }
}

// Data only. Applying a new catalog never starts playback or edits a user's route.
struct LiveCatalog: Codable {
    struct Route: Codable {
        let name: String
        let points: [Trip.Point]

        var valid: Bool {
            (1...48).contains(name.count) &&
            name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " -’'".unicodeScalars.contains($0) } &&
            (2...16).contains(points.count) && points.allSatisfy { $0.valid } &&
            zip(points, points.dropFirst()).allSatisfy {
                abs($0.lat - $1.lat) + abs($0.lon - $1.lon) > 0.000001
            }
        }

        func path() -> [Trip.Point] {
            guard valid else { return [] }
            var path = [points[0]]
            for (a, b) in zip(points, points.dropFirst()) {
                let leg = Itinerary.direct(from: a, to: b)
                guard leg.count > 1, path.count + leg.count <= 12001 else { return [] }
                path.append(contentsOf: leg.dropFirst())
            }
            return path
        }
    }

    let schema: Int
    let revision: Int
    let speeds: [Int]
    let minutes: [Int]
    let routes: [Route]
    static let bundled = LiveCatalog(schema: 1, revision: 0, speeds: [100,1000,5000,10000],
                                     minutes: [5,15,30,60], routes: [])

    static func decode(_ data: Data, after revision: Int) -> LiveCatalog? {
        guard data.count <= 65536,
              let next = try? JSONDecoder().decode(LiveCatalog.self, from: data),
              next.schema == 1, next.revision > revision,
              (1...10).contains(next.speeds.count), next.speeds == Set(next.speeds).sorted(),
              next.speeds.allSatisfy({ (100...10000).contains($0) && $0 % 100 == 0 }),
              (1...8).contains(next.minutes.count), next.minutes == Set(next.minutes).sorted(),
              next.minutes.allSatisfy({ (1...10080).contains($0) }),
              next.routes.count <= 20, Set(next.routes.map(\.name)).count == next.routes.count,
              next.routes.allSatisfy({ !$0.path().isEmpty }) else { return nil }
        return next
    }
}
