import Foundation

@main struct LocalPacketTests {
    static func main() {
        var packet = Data([69,0,0,40,0,1,0,0,64,6,0,0,10,7,0,2,10,7,0,1])
        packet.append(Data(repeating: 0, count: 20))
        var expected = packet
        expected[15] = 1
        expected[19] = 2
        precondition(LocalPacket.reflected(packet) == expected)
        precondition(LocalPacket.reflected(expected) == nil)
        precondition(LocalPacket.reflected(Data()) == nil)
        packet[16] = 8
        precondition(LocalPacket.reflected(packet) == nil)
        print("Local packet checks passed")
    }
}
