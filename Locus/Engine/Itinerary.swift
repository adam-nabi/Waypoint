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

    var valid: Bool {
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
