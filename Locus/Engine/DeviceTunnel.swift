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

// An installer progress callback proves iOS received the request. A completed
// file transfer alone does not. Neither proves the new build is running.
struct UpdateExit {
    enum Action { case wait, explain, dismiss }
    private(set) var requested = false
    private var last: Int64 = 0
    private var changedAt: TimeInterval = 0

    mutating func step(units: Int64, now: TimeInterval, completed: Bool = false) -> Action {
        guard !requested else { return .wait }
        if units != last {
            last = units
            changedAt = now
        }
        if completed || (units >= 2 && now - changedAt >= 15) {
            requested = true
            return .dismiss
        }
        return units == 1 && now - changedAt >= 30 ? .explain : .wait
    }
}

enum ForegroundInstall {
    static func ready(version: String?, attempted: String?, active: Bool, busy: Bool,
                      saved: Bool, paired: Bool, connected: Bool) -> Bool {
        guard let version, version != attempted else { return false }
        return active && !busy && saved && paired && connected
    }
}

// System authentication can briefly leave the app inactive. Never start
// a transfer in the background or after an interrupted foreground wait.
enum UpgradeReadiness {
    enum Decision { case proceed, wait, stopped, timedOut }
    static func decide(active: Bool, background: Bool, elapsed: TimeInterval) -> Decision {
        if background { return .stopped }
        if elapsed >= 15 { return .timedOut }
        return active ? .proceed : .wait
    }
}

enum UpdateReceipt {
    static func confirmed(pending: String, installed: String?) -> Bool {
        !pending.isEmpty && pending == installed
    }
}
