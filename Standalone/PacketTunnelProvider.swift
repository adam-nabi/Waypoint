import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let state = DispatchQueue(label: "waypoint.local.tunnel")
    private var expiry: DispatchSourceTimer?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["10.7.0.2"], subnetMasks: ["255.255.255.255"])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: "10.7.0.1", subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ipv4
        settings.mtu = 1280
        setTunnelNetworkSettings(settings) { error in
            self.state.async {
                if let error { completionHandler(error); return }
                let timer = DispatchSource.makeTimerSource(queue: self.state)
                timer.setEventHandler { [weak self] in self?.cancelTunnelWithError(nil) }
                timer.schedule(deadline: .now() + 90)
                self.expiry = timer
                timer.resume()
                self.readLocalPackets()
                completionHandler(nil)
            }
        }
    }

    private func readLocalPackets() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.state.async {
                guard let expiry = self.expiry else { return }
                let replies = packets.compactMap(LocalPacket.reflected)
                if !replies.isEmpty {
                    expiry.schedule(deadline: .now() + 90)
                    let types = Array(repeating: NSNumber(value: AF_INET), count: replies.count)
                    self.packetFlow.writePackets(replies, withProtocols: types)
                }
                self.readLocalPackets()
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        state.async {
            self.expiry?.cancel()
            self.expiry = nil
            completionHandler()
        }
    }
}
