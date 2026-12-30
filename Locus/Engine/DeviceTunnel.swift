import Foundation

enum TunnelConfig {
    /// LocalDevVPN / SideStore-style loopback tunnel endpoint.
    static let defaultIP = "10.7.0.1"
    static let defaultsKey = "locus.targetDeviceIP"

    static var targetIP: String {
        #if WAYPOINT_INTEGRATED
        return defaultIP
        #else
        let stored = UserDefaults.standard.string(forKey: defaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stored, !stored.isEmpty else { return defaultIP }
        // LocalDevVPN now shows addresses as CIDR (`10.7.0.1/32`).
        let host = stored.split(separator: "/").first.map(String.init) ?? stored
        return host.isEmpty ? defaultIP : host
        #endif
    }

    static func setTargetIP(_ value: String) {
        UserDefaults.standard.set(value, forKey: defaultsKey)
    }
}

// A bind failure does not establish whether another responder is usable.
// Only the paired tunnel handshake can establish that.
enum UpdateLoopback: Equatable {
    case started
    case checkExisting
    case failed(Int32)

    static func acquire(start: () -> Int32, pause: (TimeInterval) -> Void) -> UpdateLoopback {
        for delay in [0.0, 0.2, 0.5, 1.0] {
            if delay > 0 { pause(delay) }
            switch start() {
            case 0: return .started
            case -4: continue
            case let code: return .failed(code)
            }
        }
        return .checkExisting
    }
}
