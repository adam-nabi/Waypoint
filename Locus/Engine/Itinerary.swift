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
