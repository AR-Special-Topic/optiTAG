import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PPFRMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case rgb = "00", c6 = "10", rgbSlerp = "01", c6Slerp = "11"
    var id: String { rawValue }
    var wireID: UInt8 { UInt8(rawValue, radix: 2)! }
    var isC6: Bool { wireID & 2 != 0 }
    var isSlerp: Bool { wireID & 1 != 0 }
    var profile: UInt8 { isC6 ? 2 : 1 }
    var title: String {
        switch self {
        case .rgb: "00 · Standard RGB"
        case .c6: "10 · C6 Frequency"
        case .rgbSlerp: "01 · SlerpFace"
        case .c6Slerp: "11 · C6 + SlerpFace"
        }
    }
}

struct PPFRNamespace: Codable, Sendable {
    let mode: PPFRMode
    let modelHash: String
    let preprocessing: String
    var modelVersion: String { "ag4-mode\(mode.rawValue)-fp16-v1.0.0" }
    var protection: String { mode.isSlerp ? "SLERPFACE_S3_A09_B05_V1" : "NONE_UNPROTECTED" }
}

struct PPFRModelAssets: Decodable, Sendable {
    struct Model: Decodable, Sendable {
        struct Package: Decodable, Sendable { let aggregate_sha256: String }
        let coreml_packages: [String: Package]
    }
    struct Thresholds: Decodable, Sendable {
        struct Seed: Decodable, Sendable {
            let seed: Int
            let openset_fpir001_threshold: Double
        }
        let validation_per_seed_thresholds: [Seed]
        let ag3e_locked_reference_thresholds: [String: Double]
    }
    let models: [String: Model]
    let thresholds: [String: Thresholds]
    let rgb_version: String
    let c6_version: String

    static func load() throws -> Self {
        guard let url = Bundle.main.url(forResource: "PPFRModelAssets", withExtension: "json") else {
            throw PPFRFailure.message("缺少 AG-4 模型清單")
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func namespace(_ mode: PPFRMode) throws -> PPFRNamespace {
        guard let hash = models[mode.rawValue]?.coreml_packages["fp16"]?.aggregate_sha256 else {
            throw PPFRFailure.message("模式缺少模型雜湊")
        }
        return PPFRNamespace(mode: mode, modelHash: hash, preprocessing: mode.isC6 ? c6_version : rgb_version)
    }

    func threshold(_ mode: PPFRMode, seed: Int) throws -> Double {
        if let entry = thresholds[mode.rawValue] {
            if mode == .rgb, let locked = entry.ag3e_locked_reference_thresholds["openset_identification_fpir_001_threshold"] {
                return locked
            }
            if let point = entry.validation_per_seed_thresholds.first(where: { $0.seed == seed }) {
                return point.openset_fpir001_threshold
            }
        }
        throw PPFRFailure.message("找不到此模式的 Validation operating point")
    }
}

enum PPFROutput: Sendable {
    case embedding([Float])
    case groups([Float], [Float])
}

struct PPFRInference: Sendable {
    var output: PPFROutput
    let decodeMS: Double
    let loadMS: Double?
    let inferenceMS: Double
}

actor PPFRModel {
    private var cache: [PPFRMode: MLModel] = [:]

    static func c6Values(_ data: Data) throws -> [Float] {
        guard data.count == 24_696 else { throw PPFRFailure.message("C6 必須為 24,696 bytes") }
        var values = [Float]()
        values.reserveCapacity(12_348)
        for offset in stride(from: 0, to: data.count, by: 2) {
            let value = Float(Float16(bitPattern: data.uint16LE(at: offset)))
            guard value.isFinite else { throw PPFRFailure.message("C6 含非有限數值") }
            values.append(value)
        }
        return values
    }

    static func rgbValues(_ data: Data) throws -> [Float] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) == UTType.jpeg.identifier as CFString,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == 112, image.height == 112,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw PPFRFailure.message("需要 112×112 aligned JPEG")
        }
        let count = 112 * 112
        var rgba = [UInt8](repeating: 0, count: count * 4)
        let success = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 112, height: 112,
                                          bitsPerComponent: 8, bytesPerRow: 112 * 4, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                            CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 112, height: 112))
            return true
        }
        guard success else { throw PPFRFailure.message("JPEG RGB 轉換失敗") }
        return (0..<3).flatMap { channel in
            (0..<count).map { (Float(rgba[4 * $0 + channel]) - 127.5) / 127.5 }
        }
    }

    func predict(_ data: Data, mode: PPFRMode) throws -> PPFRInference {
        let start = DispatchTime.now().uptimeNanoseconds
        let values = try mode.isC6 ? Self.c6Values(data) : Self.rgbValues(data)
        let dimensions = mode.isC6 ? [1,63,14,14] : [1,3,112,112]
        let input = try MLMultiArray(shape: dimensions.map { NSNumber(value: $0) }, dataType: .float32)
        for (index, value) in values.enumerated() { input[index] = NSNumber(value: value) }
        let decodeMS = Self.elapsed(start)
        var loadMS: Double?
        if cache[mode] == nil {
            let start = DispatchTime.now().uptimeNanoseconds
            let modelName = "ir18_exp\(mode.rawValue)"
            guard let url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") else {
                throw PPFRFailure.message("缺少 \(modelName)。請依模型安裝文件加入 AG-4 FP16 資產。")
            }
            cache[mode] = try MLModel(contentsOf: url, configuration: MLModelConfiguration())
            loadMS = Self.elapsed(start)
        }
        guard let model = cache[mode] else { throw PPFRFailure.message("模型載入失敗") }
        let inputName = mode.isC6 ? "c6_tensor" : "image"
        guard let constraint = model.modelDescription.inputDescriptionsByName[inputName]?.multiArrayConstraint,
              constraint.shape.map(\.intValue) == dimensions, constraint.dataType == .float32 else {
            throw PPFRFailure.message("Core ML input contract 不相容")
        }
        let features = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: input)])
        let inferenceStart = DispatchTime.now().uptimeNanoseconds
        let output = try model.prediction(from: features)
        let inferenceMS = Self.elapsed(inferenceStart)
        func read(_ name: String, shape: [Int]) throws -> [Float] {
            guard let value = output.featureValue(for: name)?.multiArrayValue,
                  value.dataType == .float32, value.shape.map(\.intValue) == shape else {
                throw PPFRFailure.message("Core ML output \(name) contract 不相容")
            }
            let result = (0..<value.count).map { index in
                var remainder = index
                var coordinates = [NSNumber]()
                for dimension in shape.reversed() {
                    coordinates.append(NSNumber(value: remainder % dimension))
                    remainder /= dimension
                }
                return value[Array(coordinates.reversed())].floatValue
            }
            guard result.allSatisfy(\.isFinite) else { throw PPFRFailure.message("Core ML 輸出含非有限值") }
            return result
        }
        let result: PPFROutput = try mode.isSlerp
            ? .groups(read("group_features", shape: [1,49,16]), read("group_weights", shape: [1,49]))
            : .embedding(read("embedding", shape: [1,512]))
        return PPFRInference(output: result, decodeMS: decodeMS, loadMS: loadMS, inferenceMS: inferenceMS)
    }

    nonisolated static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
}
