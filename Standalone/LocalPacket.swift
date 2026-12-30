import Foundation

enum LocalPacket {
    // Only the point-to-point pair belongs to this interface. Swapping the
    // addresses preserves both IPv4 and TCP pseudo-header checksum sums.
    static func reflected(_ packet: Data) -> Data? {
        var bytes = [UInt8](packet)
        guard bytes.count >= 20, bytes[0] >> 4 == 4, bytes[9] == 6,
              Int(bytes[2]) * 256 + Int(bytes[3]) == bytes.count,
              (5...15).contains(bytes[0] & 15),
              Int(bytes[0] & 15) * 4 <= bytes.count,
              bytes[12..<16].elementsEqual([10,7,0,2]),
              bytes[16..<20].elementsEqual([10,7,0,1]) else { return nil }
        bytes.swapAt(15, 19)
        return Data(bytes)
    }
}
