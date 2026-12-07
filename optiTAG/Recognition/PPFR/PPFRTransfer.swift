import Foundation

struct PPFRTransfer {
    let metadata: Data
    let length: Int
    let crc: UInt32
    let beganAt = DispatchTime.now().uptimeNanoseconds
    private(set) var firstChunkAt: UInt64?
    private(set) var lastChunkAt: UInt64?
    private(set) var chunks: [UInt16: Data] = [:]
    private var expected: UInt16?
    private var assembledLength = 0

    init(metadata: Data, profile: UInt8) throws {
        guard metadata.count == 10, metadata[8] == 1, metadata[9] == profile else {
            throw ProtocolValidationError.invalidLength
        }
        length = Int(metadata.uint32LE(at: 0))
        guard (1...163_840).contains(length), profile != 2 || length == 24_696 else {
            throw ProtocolValidationError.invalidLength
        }
        crc = metadata.uint32LE(at: 4)
        self.metadata = metadata
    }

    mutating func add(_ packet: Packet) throws {
        let count = packet.header.totalChunks
        let index = packet.header.chunkIndex
        guard count > 0, Int(count) <= length, index < count,
              expected == nil || expected == count, !packet.payload.isEmpty else {
            throw ProtocolValidationError.invalidSequence
        }
        expected = count
        if let previous = chunks[index] {
            guard previous == packet.payload else { throw ProtocolValidationError.invalidSequence }
            return
        }
        assembledLength += packet.payload.count
        guard assembledLength <= length else { throw ProtocolValidationError.invalidLength }
        chunks[index] = packet.payload
        let now = DispatchTime.now().uptimeNanoseconds
        firstChunkAt = firstChunkAt ?? now
        lastChunkAt = now
    }

    func finish(metadata: Data) throws -> Data {
        guard metadata == self.metadata, let expected, Int(expected) == chunks.count,
              assembledLength == length else { throw ProtocolValidationError.invalidLength }
        var data = Data(capacity: length)
        for index in 0..<expected {
            guard let part = chunks[index] else { throw ProtocolValidationError.invalidSequence }
            data.append(part)
        }
        guard CRC32.checksum(data) == crc else { throw ProtocolValidationError.crcMismatch }
        return data
    }
}
