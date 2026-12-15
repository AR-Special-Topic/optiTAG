import Foundation

/// Optional local-model integration check. Pass a directory containing compiled macOS models.
@main struct CoreMLFaceModelChecks {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let models = try CoreMLFaceModels(directory: directory, computeUnits: .cpuOnly)
        let detection = try models.detect(pixels: [Float](repeating: 0, count: 3 * 640 * 640))
        precondition(detection.map(\.count) == [12800, 3200, 800, 51200, 12800, 3200, 128000, 32000, 8000])
        let input = [Float](repeating: 0, count: 3 * 112 * 112)
        let first = try models.recognize(pixels: input)
        let second = try models.recognize(pixels: input)
        precondition(first.count == 1 && first[0].count == 512)
        precondition(first[0].allSatisfy(\.isFinite))
        precondition(first[0].reduce(Float(0)) { $0 + $1 * $1 } > 0)
        precondition(zip(first[0], second[0]).allSatisfy { abs($0 - $1) < 0.00001 })
        do {
            _ = try models.detect(pixels: [])
            fatalError("Expected invalid tensor")
        } catch CoreMLFaceModels.Failure.invalidTensor {}
        do {
            _ = try CoreMLFaceModels(directory: directory.appendingPathComponent("missing"))
            fatalError("Expected missing model")
        } catch CoreMLFaceModels.Failure.missingModel {}
        print("Core ML model checks passed: loading, SCRFD ordering, finite 512D embeddings, repeatability and invalid input")
    }
}
