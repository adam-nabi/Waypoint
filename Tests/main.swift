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
