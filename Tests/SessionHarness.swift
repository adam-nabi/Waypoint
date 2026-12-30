import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T }
enum MKDirectionsTransportType { case walking, automobile }
typealias CLLocationSpeed = Double
struct CLLocationCoordinate2D { let latitude, longitude: Double }
func CLLocationCoordinate2DIsValid(_ p: CLLocationCoordinate2D) -> Bool {
    Trip.Point(lat:p.latitude, lon:p.longitude).valid
}
struct CLLocation {
    var latitude, longitude: Double
    func distance(from other: CLLocation) -> Double { hypot(latitude-other.latitude, longitude-other.longitude)*111000 }
}
struct CGVector { var dx, dy: Double; static let zero = CGVector(dx:0,dy:0) }
enum UIBackgroundTaskIdentifier { case invalid }
struct BackgroundKeepAlive { var lastKnownCoordinate: CLLocationCoordinate2D?; func start() {} }
struct PairingStore { var hasPairingFile = true; let pairingPath = "" }
enum TunnelConfig { static let targetIP = "mock" }
@MainActor final class SessionVPN {
    static let shared = SessionVPN()
    var automatic = false
    var starts = 0
    var stops = 0
    var fail = false
    func connect() async throws {
        starts += 1
        if fail { throw URLError(.cannotConnectToHost) }
    }
    func disconnect() { stops += 1 }
}
enum LocationEngine {
    static var isSessionActive = false
    static var calls = 0
    static var clears = 0
    static func connect(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Result<Void,NSError> {
        set(latitude: latitude, longitude: longitude, pairingPath: pairingPath, deviceIP: deviceIP)
    }
    static func set(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Result<Void,NSError> {
        isSessionActive = true
        calls += 1
        return .success(())
    }
    static func clear() -> Result<Void,NSError> {
        isSessionActive = false
        clears += 1
        return .success(())
    }
}
@main struct SessionTests {
    @MainActor static func main() async throws {
        let user = UserDefaults.standard
        for key in ["waypoint.queue","locus.recents","locus.favorites"] { user.removeObject(forKey:key) }
        let pair = PairingStore()
        let session = SpoofSession()
        let a = CLLocationCoordinate2D(latitude: 45,longitude: -111)
        let b = CLLocationCoordinate2D(latitude: 45.001,longitude: -111)
        let xml = GPXCodec.export([a,b],name:"Home & <Park>")
        let points = try GPXCodec.decode(Data(xml.utf8))
        precondition(points.count == 2 && points[1].latitude == b.latitude)
        let bad = xml.replacingOccurrences(of:"45.001000",with:"NaN")
        precondition((try? GPXCodec.decode(Data(bad.utf8))) == nil)
        let mixed = "<gpx><rtept lon='1' lat='2'/><trkpt lat='3' lon='4'/></gpx>"
        let mixedPoints = try GPXCodec.decode(Data(mixed.utf8))
        precondition(mixedPoints.count == 2 && mixedPoints.first?.latitude == 2)
        let missing = await session.connectSelectedPin(pair)
        precondition(!missing && LocationEngine.calls == 0)
        session.teleport(to:a,pairing:pair)
        precondition(session.isBusy)
        session.teleport(to:b,pairing:pair)
        for _ in 0..<100 where session.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(session.isSpoofing && session.simulated?.latitude == a.latitude && LocationEngine.calls == 1)
        session.network = "Cellular"
        session.refreshConnection(pair)
        precondition(LocationEngine.calls == 1)
        LocationEngine.isSessionActive = false
        session.refreshConnection(pair)
        precondition(LocationEngine.calls == 2)
        session.followRoute([a,b],pairing:pair)
        try await Task.sleep(nanoseconds: 40_000_000)
        session.stop(pairing:pair)
        let count = LocationEngine.calls
        session.refreshConnection(pair)
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(!session.playing && !session.isSpoofing && count == LocationEngine.calls)
        let start = Date()
        let trip = Trip(name:"Morning", mode:"walk", path:[.init(lat:45,lon:-111),.init(lat:45.001,lon:-111)],start:start,stopMinutes:10,speed:1.5)
        precondition(session.itinerary.add(trip,now:start.addingTimeInterval(-5)))
        session.checkClock(pair)
        precondition(session.playing && session.itinerary.trips.isEmpty && session.itinerary.stopAt != nil)
        session.paused = true
        session.itinerary.stopAt = Date().addingTimeInterval(-1)
        session.checkClock(pair)
        precondition(!session.isSpoofing && !session.playing && !session.paused && LocationEngine.clears == 2)
        session.travelMode = .drive
        session.speedMultiplier = 3
        let end = CLLocationCoordinate2D(latitude:45.00001,longitude:-111)
        session.followRoute([a,end],pairing:pair)
        session.paused = true
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(session.playing && session.progress == 0)
        session.paused = false
        try await Task.sleep(nanoseconds: 600_000_000)
        precondition(!session.playing && session.progress == 1 && session.simulated?.latitude == end.latitude)
        session.stop(pairing:pair)
        for i in 1...30 {
            session.pushNamedRecent(name:"Test",coordinate:.init(latitude:Double(i),longitude:0))
        }
        precondition(session.recents.count >= 30)
        session.pin = b
        let connected = await session.connectSelectedPin(pair)
        precondition(connected && session.simulated?.latitude == b.latitude)
        let duplicate = await session.connectSelectedPin(pair)
        precondition(!duplicate)
        session.stop(pairing:pair)
        session.travelMode = .turbo
        session.speedMultiplier = 0.25
        for mph in [100.0, 1000.0, 5700.0, 10000.0] {
            session.turboMPH = mph
            precondition(abs(session.playbackSpeed - mph * 1609.344 / 3600) < 0.000001)
        }
        session.turboMPH = 1000
        precondition(abs(session.playbackSpeed - 447.04) < 0.000001)
        precondition(session.travelMode.mkTransportType == .automobile)
        precondition(TravelMode(rawValue: "turbo") == .turbo)
        // Two 111 m legs with hundreds of short segments and a duplicate corner.
        var dense = (0...200).map { CLLocationCoordinate2D(latitude: Double($0)/200000, longitude: 0) }
        dense += (0...200).map { CLLocationCoordinate2D(latitude: 0.001, longitude: Double($0)/200000) }
        let began = ProcessInfo.processInfo.systemUptime
        session.followRoute(dense, pairing:pair)
        for _ in 0..<150 where session.playing { try await Task.sleep(nanoseconds: 10_000_000) }
        let duration = ProcessInfo.processInfo.systemUptime - began
        precondition(duration >= 0.48 && duration < 1.5 && session.progress == 1)
        precondition(session.simulated?.latitude == 0.001 && session.simulated?.longitude == 0.001)
        session.followRoute([a,a,end],pairing:pair)
        try await Task.sleep(nanoseconds: 200_000_000)
        precondition(!session.playing && session.simulated?.latitude == end.latitude)
        session.stop(pairing:pair)
        session.travelMode = .drive
        precondition(session.playbackSpeed == 13.4 * 0.25)
        print("1,000 mph route checks passed")
        let vpn = SessionVPN.shared
        vpn.automatic = true
        let stops = vpn.stops
        session.teleport(to:a, pairing:pair)
        for _ in 0..<100 where session.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(session.isSpoofing && vpn.starts == 1)
        session.teleport(to:b, pairing:pair)
        precondition(vpn.starts == 1)
        session.stop(pairing:pair)
        precondition(vpn.stops == stops + 1)
        vpn.fail = true
        session.followRoute([a,b], pairing:pair)
        for _ in 0..<100 where session.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(session.status == .idle && !session.playing && vpn.stops == stops + 2)
        vpn.fail = false
        session.teleport(to:a, pairing:pair)
        for _ in 0..<100 where session.isBusy { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(session.isSpoofing)
        let stopped = vpn.stops
        session.stop(pairing: pair, keepTunnelForUpgrade: true)
        precondition(session.status == .idle && !LocationEngine.isSessionActive && vpn.stops == stopped)
        vpn.disconnect()
        precondition(vpn.stops == stopped + 1)
        print("Upgrade handoff checks passed")
        print("VPN lifecycle checks passed")
        print("Mock session passed")
    }
}
