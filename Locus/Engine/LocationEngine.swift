import Foundation
import idevice
import EMProxy

enum LocationEngineError: LocalizedError {
    case helper(Int32)
    case tunnelDetails(Int32, Int32, TunnelFailure)
    case invalidIP
    case pairingRead
    case tunnelCreate
    case remoteServer
    case simulationCreate
    case locationSet
    case locationClear
    case notActive

    var errorDescription: String? {
        switch self {
        case .helper(-4): return "Another app has the WireGuard port. Close a-Shell mini, SideInstaller and SideStore. Leave WireGuard Loopback on, then retry."
        case .helper(let code): return "WireGuard helper could not start (\(code)). Restart Waypoint and check Loopback."
        case .tunnelDetails(let code, let sub, let failure): return "\(failure.hint) (\(code)/\(sub))"
        case .invalidIP: return "Tunnel IP is invalid. Check Settings → Tunnel IP (usually 10.7.0.1)."
        case .pairingRead: return "Could not read the RPPairing file. Generate one with idevice_pair in RPPairing mode."
        case .tunnelCreate: return "Could not open the developer tunnel. Check WireGuard Loopback and Wi-Fi."
        case .remoteServer: return "Connected to the tunnel but RemoteXPC handshake failed."
        case .simulationCreate: return "Could not open Apple’s location simulation service."
        case .locationSet: return "Failed to set simulated coordinates."
        case .locationClear: return "Failed to clear simulated location."
        case .notActive: return "No active simulation session."
        }
    }

    static func from(code: Int32) -> LocationEngineError {
        switch code {
        case 1: return .invalidIP
        case 2: return .pairingRead
        case 3: return .tunnelCreate
        case 9: return .remoteServer
        case 10: return .simulationCreate
        case 11: return .locationSet
        case 12: return .locationClear
        default: return .locationSet
        }
    }
}

/// Thin Swift wrapper around idevice’s DVT location simulation (injects into locationd).
enum LocationEngine {
    private static let queue = DispatchQueue(label: "com.chrismack.locus.location", qos: .userInitiated)

    private static var tunnelError: LocationEngineError?
    private static var helperRunning = false

    private static func releaseHelper() {
        if helperRunning {
            _ = stop_emotional_damage()
            helperRunning = false
        }
    }

    private static var adapter: OpaquePointer?
    private static var handshake: OpaquePointer?
    private static var remoteServer: OpaquePointer?
    private static var locationSimulation: OpaquePointer?

    private static let ok: Int32 = 0
    private static let invalidIP: Int32 = 1
    private static let pairingRead: Int32 = 2
    private static let tunnelCreate: Int32 = 3
    private static let remoteServerCode: Int32 = 9
    private static let simulationCreate: Int32 = 10
    private static let locationSet: Int32 = 11
    private static let locationClear: Int32 = 12

    static var isSessionActive: Bool { locationSimulation != nil }

    static func prepareForInstaller() -> Bool {
        queue.sync {
            guard locationSimulation == nil else { return false }
            releaseHelper()
            return true
        }
    }

    static func connect(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Result<Void, LocationEngineError> {
        idevice_set_global_timeout(15)
        defer { idevice_set_global_timeout(5) }
        let first = set(latitude: latitude, longitude: longitude, pairingPath: pairingPath, deviceIP: deviceIP)
        if case .failure(.tunnelDetails(_, _, let failure)) = first, failure.retry {
            Thread.sleep(forTimeInterval: 1.5)
            return set(latitude: latitude, longitude: longitude, pairingPath: pairingPath, deviceIP: deviceIP)
        }
        return first
    }

    static func set(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Result<Void, LocationEngineError> {
        var result: Result<Void, LocationEngineError> = .failure(.locationSet)
        queue.sync {
            tunnelError = nil
            if LocalDevVPN.usesLoopback && !helperRunning {
                let rc = start_emotional_damage("127.0.0.1:51820")
                guard rc == 0 else {
                    result = .failure(.helper(rc))
                    return
                }
                helperRunning = true
            }
            let code = setLocked(latitude: latitude, longitude: longitude, pairingPath: pairingPath, deviceIP: deviceIP)
            if code != ok && locationSimulation == nil { releaseHelper() }
            result = code == ok ? .success(()) : .failure(tunnelError ?? .from(code: code))
        }
        return result
    }

    static func clear() -> Result<Void, LocationEngineError> {
        var result: Result<Void, LocationEngineError> = .failure(.notActive)
        queue.sync {
            let code = clearLocked()
            releaseHelper()
            result = code == ok ? .success(()) : .failure(.from(code: code))
        }
        return result
    }

    private static func cleanup() {
        if let locationSimulation {
            location_simulation_free(locationSimulation)
            self.locationSimulation = nil
        }
        if let remoteServer {
            remote_server_free(remoteServer)
            self.remoteServer = nil
        }
        if let handshake {
            rsd_handshake_free(handshake)
            self.handshake = nil
        }
        if let adapter {
            adapter_free(adapter)
            self.adapter = nil
        }
    }

    private static func setLocked(latitude: Double, longitude: Double, pairingPath: String, deviceIP: String) -> Int32 {
        if let locationSimulation {
            if let err = location_simulation_set(locationSimulation, latitude, longitude) {
                idevice_error_free(err)
                cleanup()
            } else {
                return ok
            }
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(49152).bigEndian
        let inetResult = deviceIP.withCString { inet_pton(AF_INET, $0, &address.sin_addr) }
        guard inetResult == 1 else { return invalidIP }

        var pairingHandle: OpaquePointer?
        if let pairingError = pairingPath.withCString({ rp_pairing_file_read($0, &pairingHandle) }) {
            idevice_error_free(pairingError)
            return pairingRead
        }
        guard let pairingHandle else { return pairingRead }
        defer { rp_pairing_file_free(pairingHandle) }

        let providerError = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                tunnel_create_rppairing(
                    $0,
                    socklen_t(MemoryLayout<sockaddr_in>.stride),
                    "LocusLocation",
                    pairingHandle,
                    nil,
                    nil,
                    &adapter,
                    &handshake
                )
            }
        }
        if let providerError {
            let message = providerError.pointee.message.map { String(cString: $0) } ?? ""
            tunnelError = .tunnelDetails(providerError.pointee.code, providerError.pointee.sub_code, TunnelFailure(message))
            idevice_error_free(providerError)
            cleanup()
            return tunnelCreate
        }

        if let remoteServerError = remote_server_connect_rsd(adapter, handshake, &remoteServer) {
            idevice_error_free(remoteServerError)
            cleanup()
            return remoteServerCode
        }

        if let simError = location_simulation_new(remoteServer, &locationSimulation) {
            idevice_error_free(simError)
            cleanup()
            return simulationCreate
        }
        // location_simulation_new consumes/owns remote server lifecycle alongside handle
        remoteServer = nil

        if let setError = location_simulation_set(locationSimulation, latitude, longitude) {
            idevice_error_free(setError)
            cleanup()
            return locationSet
        }
        return ok
    }

    private static func clearLocked() -> Int32 {
        guard let locationSimulation else { return locationClear }
        let err = location_simulation_clear(locationSimulation)
        cleanup()
        if let err {
            idevice_error_free(err)
            return locationClear
        }
        return ok
    }
}

#if WAYPOINT_INTEGRATED || WAYPOINT_PERSONAL
extension LocationEngine {
    // Runs on the existing device queue. A nil payload only probes both services.
    static func upgradeWaypoint(pairingPath: String, payload: Data?, progress: Progress, beforeHandoff: () throws -> Void) throws {
        try queue.sync {
            guard locationSimulation == nil else { throw UpgradeIssue("Stop location simulation before testing.") }
            idevice_set_global_timeout(20)
            defer { cleanup(); releaseHelper(); idevice_set_global_timeout(5) }
            func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ stage: String) throws {
                if let error {
                    defer { idevice_error_free(error) }
                    throw UpgradeIssue("\(stage) (\(error.pointee.code)/\(error.pointee.sub_code)).")
                }
            }
            guard LocalDevVPN.isConnected else { throw UpgradeIssue("Local tunnel is offline.") }
            var testingExisting = false
            if LocalDevVPN.usesLoopback && !helperRunning {
                switch UpdateLoopback.acquire(start: { start_emotional_damage("127.0.0.1:51820") },
                                               pause: { Thread.sleep(forTimeInterval: $0) }) {
                case .started: helperRunning = true
                case .checkExisting:
                    // Never stop a responder we did not start. Still require our normal paired session.
                    testingExisting = true
                    idevice_set_global_timeout(6)
                case .failed(let code):
                    throw UpgradeIssue(LocationEngineError.helper(code).localizedDescription)
                }
            }
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(49152).bigEndian
            guard inet_pton(AF_INET, TunnelConfig.defaultIP, &address.sin_addr) == 1 else { throw UpgradeIssue("Invalid local address.") }
            var pair: OpaquePointer?
            try check(rp_pairing_file_read(pairingPath, &pair), "Cannot read pairing")
            defer { rp_pairing_file_free(pair) }
            try check(withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.stride),
                        "Waypoint", pair, nil, nil, &adapter, &handshake)
                }
            }, testingExisting
                ? "Loopback port unavailable (-4) and pairing failed. Close a-Shell mini, SideInstaller and SideStore. Leave WireGuard Loopback on and retry on Wi-Fi"
                : "Cannot open paired tunnel")
            if testingExisting { idevice_set_global_timeout(20) }
            var proxy: OpaquePointer?
            try check(installation_proxy_connect_rsd(adapter, handshake, &proxy), "Installation service unavailable")
            defer { installation_proxy_client_free(proxy) }
            var afc: OpaquePointer?
            try check(afc_client_connect_rsd(adapter, handshake, &afc), "Transfer service unavailable")
            defer { afc_client_free(afc) }
            guard let payload else { return }
            let path = "PublicStaging/Waypoint-One.ipa"
            // Existing PublicStaging also returns an error on some releases.
            if let err = afc_make_directory(afc, "PublicStaging") { idevice_error_free(err) }
            var file: OpaquePointer?
            try check(afc_file_open(afc, path, AfcWrOnly, &file), "Cannot stage update")
            defer {
                if let error = afc_remove_path(afc, path) { idevice_error_free(error) }
            }
            let writeError = payload.withUnsafeBytes { bytes in
                afc_file_write(file, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            let closeError = afc_file_close(file)
            if let writeError {
                if let closeError { idevice_error_free(closeError) }
                try check(writeError, "Transfer failed")
            }
            try check(closeError, "Transfer did not finish")
            try Task.checkCancellation()
            try beforeHandoff()
            progress.completedUnitCount = 1
            // The synchronous proxy invokes this callback only during this call.
            let error = withExtendedLifetime(progress) {
                installation_proxy_upgrade_with_callback(proxy, path, nil, { value, context in
                    guard let context else { return }
                    let signal = Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue()
                    signal.completedUnitCount = 2 + Int64(min(value, 100))
                }, Unmanaged.passUnretained(progress).toOpaque())
            }
            try check(error, "iOS did not confirm the upgrade")
        }
    }
}
#endif
