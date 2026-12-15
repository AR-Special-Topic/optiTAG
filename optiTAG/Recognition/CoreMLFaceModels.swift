import Foundation
import CoreML

/// Validates the converted buffalo_s tensor contracts and preserves SCRFD output ordering.
final class CoreMLFaceModels {
    enum Failure: LocalizedError {
        case missingModel(String), incompatibleModel(String), invalidTensor
        var errorDescription: String? {
            switch self {
            case .missingModel(let name): return "找不到 Core ML 模型：\(name)"
            case .incompatibleModel(let name): return "Core ML 模型輸入或輸出格式不相容：\(name)"
            case .invalidTensor: return "Core ML 張量格式或數值錯誤"
            }
        }
    }

    private let detector: MLModel
    private let recognizer: MLModel
    private let detectorOutputs: [String]
    private let recognizerOutputs: [String]

    init(directory: URL? = nil, computeUnits: MLComputeUnits = .all) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        func load(_ name: String) throws -> MLModel {
            let url = directory?.appendingPathComponent(name + ".mlmodelc")
                ?? Bundle.main.url(forResource: name, withExtension: "mlmodelc")
            guard let url, FileManager.default.fileExists(atPath: url.path) else { throw Failure.missingModel(name) }
            return try MLModel(contentsOf: url, configuration: configuration)
        }
        let detection = try load("det_500m")
        let recognition = try load("w600k_mbf")
        detectorOutputs = try Self.validate(detection, name: "det_500m", inputSize: 640,
            outputShapes: [1, 4, 10].flatMap { width in [12800, 3200, 800].map { [$0, width] } })
        recognizerOutputs = try Self.validate(recognition, name: "w600k_mbf", inputSize: 112, outputShapes: [[1, 512]])
        detector = detection
        recognizer = recognition
    }

    private static func validate(_ model: MLModel, name: String, inputSize: Int, outputShapes: [[Int]]) throws -> [String] {
        let description = model.modelDescription
        guard description.inputDescriptionsByName.count == 1,
              let input = description.inputDescriptionsByName["input"]?.multiArrayConstraint,
              input.shape.map({ $0.intValue }) == [1, 3, inputSize, inputSize],
              input.dataType == .float32,
              description.outputDescriptionsByName.count == outputShapes.count else { throw Failure.incompatibleModel(name) }
        // Use shapes instead of generated names (var_672 etc.) or dictionary iteration order.
        return try outputShapes.map { shape in
            let matches = description.outputDescriptionsByName.filter {
                $0.value.multiArrayConstraint?.shape.map { $0.intValue } == shape
            }
            guard matches.count == 1, let key = matches.first?.key else { throw Failure.incompatibleModel(name) }
            return key
        }
    }

    func detect(pixels: [Float]) throws -> [[Float]] {
        try infer(detector, outputs: detectorOutputs, pixels: pixels, size: 640)
    }

    func recognize(pixels: [Float]) throws -> [[Float]] {
        try infer(recognizer, outputs: recognizerOutputs, pixels: pixels, size: 112)
    }

    private func infer(_ model: MLModel, outputs: [String], pixels: [Float], size: Int) throws -> [[Float]] {
        guard pixels.count == 3 * size * size else { throw Failure.invalidTensor }
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
        if input.strides.map({ $0.intValue }) == [3 * size * size, size * size, size, 1] {
            pixels.withUnsafeBufferPointer { buffer in
                input.dataPointer.assumingMemoryBound(to: Float.self).update(from: buffer.baseAddress!, count: buffer.count)
            }
        } else {
            for index in pixels.indices { input[index] = NSNumber(value: pixels[index]) }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: input)])
        let prediction = try model.prediction(from: provider)
        return try outputs.map { name in
            guard let tensor = prediction.featureValue(for: name)?.multiArrayValue else { throw Failure.invalidTensor }
            var expectedStride = 1
            var contiguous = true
            for (dimension, stride) in zip(tensor.shape.reversed(), tensor.strides.reversed()) {
                if dimension.intValue > 1 && stride.intValue != expectedStride { contiguous = false }
                expectedStride *= dimension.intValue
            }
            let values: [Float]
            if contiguous && tensor.dataType == .float32 {
                values = Array(UnsafeBufferPointer(start: tensor.dataPointer.assumingMemoryBound(to: Float.self), count: tensor.count))
            } else {
                values = (0..<tensor.count).map { tensor[$0].floatValue }
            }
            guard values.allSatisfy({ $0.isFinite }) else { throw Failure.invalidTensor }
            return values
        }
    }
}
