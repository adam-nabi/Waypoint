import Foundation
let now = Date(timeIntervalSince1970: 10000)
func trip(_ t: Double, _ lat: Double = 10) -> Trip {
    Trip(name: "Test", mode: "walk", path: [.init(lat: lat, lon: 9), .init(lat: 1, lon: 1)], start: now.addingTimeInterval(t), stopMinutes: 5, speed: 1.4)
}
var q = Itinerary()
let a = trip(10), b = trip(20)
precondition(!q.add(trip(-1), now: now))
precondition(!q.add(trip(5,91), now: now))
precondition(q.add(b, now: now))
precondition(q.add(a, now: now))
precondition(!q.add(trip(10), now: now))
precondition(q.next(now: now) == .wait)
precondition(q.next(now: a.start) == .start(a.id))
q.stopAt = a.start
precondition(q.next(now: a.start) == .stop)
q = try JSONDecoder().decode(Itinerary.self, from: JSONEncoder().encode(q))
precondition(q.stopAt == a.start)
q.stopAt = nil
q.remove(a.id)
precondition(q.next(now: now.addingTimeInterval(90)) == .missed(b.id))
q.remove(b.id)
precondition(q.next(now: now.addingTimeInterval(90)) == .wait)
precondition(abs(Itinerary.longitude(179,-179,fraction:0.5)) == 180)
precondition(Itinerary.longitude(-70,-80,fraction:0.5) == -75)
print("Itinerary checks passed")

precondition(!TunnelFailure("connect: Permission denied").retry)
precondition(TunnelFailure("connect: Network is unreachable").retry)
let tls = TunnelFailure("InternalError(TLS tunnel: Operation Timeout)")
precondition(tls.retry && tls.hint.contains("second connection"))
let denied = TunnelFailure("connect: Connection refused")
precondition(denied.retry && denied.hint.contains("pairing service"))
precondition(!TunnelFailure("pair-verify private details").hint.contains("private details"))

let hash = String(repeating:"a",count:64)
let url = WaypointFeed.base + "/releases/download/v1.0.10/Waypoint.ipa"
let rel = WaypointFeed.Release(version:"1.0.10",downloadURL:url,sha256:hash,size:5000)
let feed = WaypointFeed(apps:[.init(bundleIdentifier:"app.waypoint.gpsstudio",versions:[rel])])
let upgrade = try feed.update(from:"1.0.9")
let same = try feed.update(from:"1.0.10")
let downgrade = try feed.update(from:"1.1.0")
precondition(upgrade != nil && same == nil && downgrade == nil)
precondition(rel.installerURL?.absoluteString.removingPercentEncoding == "ashellmini:siboot install " + url)
for bad in [url+"?extra",url+";echo",url.replacingOccurrences(of:"github.com",with:"example.org")] {
    precondition(WaypointFeed.Release(version:"1.0.10",downloadURL:bad,sha256:hash,size:10).installerURL == nil)
}
precondition(!WaypointFeed.Release(version:"1.0.10",downloadURL:url,sha256:"bad",size:1).valid)
print("Update feed checks passed")

let ocean = Itinerary.direct(from: .init(lat: 40, lon: -70), to: .init(lat: 50, lon: -10))
precondition(ocean.count > 2 && ocean.allSatisfy { $0.valid })
precondition(ocean.first?.lon == -70 && ocean.last?.lon == -10)
let crossing = Itinerary.direct(from: .init(lat: 0, lon: 179), to: .init(lat: 0, lon: -179))
precondition(crossing.allSatisfy { abs($0.lon) >= 179 && abs($0.lat) < 0.0001 })
precondition(Itinerary.direct(from: .init(lat: 0, lon: 0), to: .init(lat: 0, lon: 0)).isEmpty)
precondition(Itinerary.direct(from: .init(lat: 0, lon: 0), to: .init(lat: 0, lon: 0.001)).count == 2)
precondition(Itinerary.direct(from: .init(lat: 0, lon: 0), to: .init(lat: 0, lon: 180)).allSatisfy { $0.valid })
print("Direct route checks passed")

let catalogBytes = try Data(contentsOf: URL(fileURLWithPath: "live.json"))
let catalog = LiveCatalog.decode(catalogBytes, after: 0)!
precondition(LiveCatalog.decode(try! JSONEncoder().encode(LiveCatalog.bundled), after: -1)?.revision == 0)
precondition(LiveCatalog.decode(try! JSONEncoder().encode(catalog), after: -1)?.revision == catalog.revision)
precondition(LiveCatalog.decode(catalogBytes, after: catalog.revision) == nil)
precondition(LiveCatalog.decode(catalogBytes, after: catalog.revision + 1) == nil)
precondition(LiveCatalog.decode(Data(repeating: 0, count: 65537), after: 0) == nil)
let invalid = LiveCatalog(schema: 1, revision: 2, speeds: [10100], minutes: [5], routes: [])
let invalidBytes = try JSONEncoder().encode(invalid)
precondition(LiveCatalog.decode(invalidBytes, after: 0) == nil)
for route in catalog.routes {
    let path = route.path()
    precondition(path.first?.lat == route.points.first?.lat && path.last?.lon == route.points.last?.lon)
}
print("Live catalog checks passed")

func loopbackTest(_ sequence: [Int32], _ expected: UpdateLoopback, _ sleeps: Int) {
    var results = sequence
    var delays = [TimeInterval]()
    let outcome = UpdateLoopback.acquire(start: { results.removeFirst() }, pause: { delays.append($0) })
    precondition(results.isEmpty && outcome == expected && delays.count == sleeps)
}
loopbackTest([0], .started, 0)
loopbackTest([-4, -4, 0], .started, 2)
loopbackTest([-4, -4, -4, -4], .checkExisting, 3)
loopbackTest([-4, -5], .failed(-5), 1)
loopbackTest([-2], .failed(-2), 0)
print("Update loopback checks passed")

var exitPlan = UpdateExit()
precondition(exitPlan.step(units: 0, now: 50) == .wait)
precondition(exitPlan.step(units: 1, now: 60) == .wait)
precondition(exitPlan.step(units: 1, now: 90) == .explain)
precondition(exitPlan.step(units: 2, now: 92) == .wait)
precondition(exitPlan.step(units: 50, now: 106) == .wait)
precondition(exitPlan.step(units: 50, now: 120) == .wait)
precondition(exitPlan.step(units: 50, now: 121) == .dismiss)
precondition(exitPlan.step(units: 102, now: 124, completed: true) == .wait)
var quickExit = UpdateExit()
precondition(quickExit.step(units: 1, now: 1, completed: true) == .dismiss)
print("Update dismissal checks passed")

for mask in 0..<64 {
    let ready = ForegroundInstall.ready(version: "2", attempted: "1", active: mask & 1 != 0,
        busy: mask & 2 != 0, saved: mask & 4 != 0, paired: mask & 8 != 0, connected: mask & 16 != 0)
    precondition(ready == (mask & 31 == 29))
}
for target: String? in [nil, "2"] {
    precondition(!ForegroundInstall.ready(version: target, attempted: "2", active: true,
        busy: false, saved: true, paired: true, connected: true))
}
print("Automatic update eligibility checks passed")

precondition(UpgradeReadiness.decide(active: false, background: false, elapsed: 3) == .wait)
precondition(UpgradeReadiness.decide(active: true, background: false, elapsed: 4) == .proceed)
precondition(UpgradeReadiness.decide(active: false, background: true, elapsed: 1) == .stopped)
precondition(UpgradeReadiness.decide(active: false, background: false, elapsed: 15) == .timedOut)
precondition(UpgradeReadiness.decide(active: true, background: false, elapsed: 16) == .timedOut)
print("Foreground recovery checks passed")

precondition(UpdateReceipt.confirmed(pending: "1.0.29", installed: "1.0.29"))
precondition(!UpdateReceipt.confirmed(pending: "1.0.29", installed: "1.0.28"))
precondition(!UpdateReceipt.confirmed(pending: "", installed: ""))
precondition(!UpdateReceipt.confirmed(pending: "1.0.29", installed: nil))
print("Installed version confirmation checks passed")
