import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

private struct Golden: Decodable {
    let name: String
    let gallery_features: [Float]
    let gallery_weights: [Float]
    let query_features: [Float]
    let query_weights: [Float]
    let key: [Float]
    let mask: [Bool]
    let score: Double
}

@main struct PPFRContractChecks {
    static func main() throws {
        var data = Data()
        data.appendLE(UInt32(4))
        let sample = Data([1, 2, 3, 4])
        data.appendLE(CRC32.checksum(sample))
        data.append(contentsOf: [1, 1])
        var transfer = try PPFRTransfer(metadata: data, profile: 1)
        let second = Packet(header: PacketHeader(messageType: .ppfrChunk, flags: 1, requestID: 75, imageID: 91,
                                                 chunkIndex: 1, totalChunks: 2, reserved: 0x10000),
                            payload: sample.suffix(2))
        let first = Packet(header: PacketHeader(messageType: .ppfrChunk, flags: 1, requestID: 75, imageID: 91,
                                                chunkIndex: 0, totalChunks: 2, reserved: 0x10000),
                           payload: sample.prefix(2))
        try transfer.add(Packet.decode(second.encoded()))
        try transfer.add(Packet.decode(second.encoded()))
        do {
            _ = try transfer.finish(metadata: data)
            preconditionFailure("Missing chunk accepted")
        } catch ProtocolValidationError.invalidLength {}
        try transfer.add(Packet.decode(first.encoded()))
        let assembled = try transfer.finish(metadata: data)
        precondition(assembled == sample)
        var corrupted = second.encoded()
        corrupted[corrupted.count - 1] ^= 1
        do {
            _ = try Packet.decode(corrupted)
            preconditionFailure("Corrupt chunk accepted")
        } catch ProtocolValidationError.crcMismatch {}

        var c6 = Data(repeating: 0, count: 24_696)
        c6[1] = 0x3c
        let values = try PPFRModel.c6Values(c6)
        precondition(values.count == 12_348 && values[0] == 1)
        c6[1] = 0x7c
        do {
            _ = try PPFRModel.c6Values(c6)
            preconditionFailure("Non-finite half accepted")
        } catch PPFRFailure.message(_) {}

        var image = [UInt8](repeating: 0, count: 112 * 112 * 4)
        for offset in stride(from: 0, to: image.count, by: 4) {
            image[offset] = 255
            image[offset + 3] = 255
        }
        let jpeg = NSMutableData()
        let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)!
        let rendered = image.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: 112, height: 112, bitsPerComponent: 8,
                      bytesPerRow: 448, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!.makeImage()!
        }
        CGImageDestinationAddImage(destination, rendered, nil)
        precondition(CGImageDestinationFinalize(destination))
        let pixels = try PPFRModel.rgbValues(jpeg as Data)
        precondition(pixels[0] > 0.95 && pixels[112*112] < -0.95 && pixels[2*112*112] < -0.95)

        let goldenFile = URL(fileURLWithPath: CommandLine.arguments[1])
        let goldens = try JSONDecoder().decode([Golden].self, from: Data(contentsOf: goldenFile))
        for fixture in goldens {
            let template = try SlerpFace.enroll(features: fixture.gallery_features, weights: fixture.gallery_weights,
                                               explicitKey: fixture.key, explicitMask: fixture.mask)
            let score = try SlerpFace.match(template, features: fixture.query_features, weights: fixture.query_weights)
            precondition(abs(score - fixture.score) <= 1e-5, fixture.name)
        }
        print("PASS BLE packet integrity, duplicate/out-of-order chunks, C6 FP16, RGB preparation, \(goldens.count) SlerpFace scores")
    }
}
