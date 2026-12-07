import Foundation
import Security

enum PPFRFailure: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct SFTemplate {
    let protected: [Float]
    let key: [Float]
    let mask: [Bool]
}

enum SlerpFace {
    static let groups = 49
    static let width = 16
    static let count = groups * width

    static func unit(_ values: [Double], epsilon: Double = 1e-12) -> ([Double], Bool) {
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm > epsilon else { return (Array(repeating: 0, count: values.count), false) }
        return (values.map { $0 / norm }, true)
    }

    static func rotate(_ source: [Float], _ key: [Float], alpha: Double) -> [Float] {
        let epsilon = 1e-7
        let (u, hasU) = unit(source.map(Double.init), epsilon: epsilon)
        let (v, hasV) = unit(key.map(Double.init), epsilon: epsilon)
        let zeros = Array(repeating: Float(0), count: source.count)
        if !hasU && !hasV { return zeros }
        if !hasU { return alpha > 0 ? v.map(Float.init) : zeros }
        if !hasV { return alpha < 1 ? u.map(Float.init) : zeros }
        if alpha <= 0 { return u.map(Float.init) }
        if alpha >= 1 { return v.map(Float.init) }

        let dot = min(1, max(-1, zip(u, v).reduce(0) { $0 + $1.0 * $1.1 }))
        if dot > 1 - 1e-6 {
            return unit(zip(u, v).map { (1 - alpha) * $0 + alpha * $1 }, epsilon: epsilon).0.map(Float.init)
        }
        if dot < -1 + 1e-6 {
            let index = u.indices.min { abs(u[$0]) < abs(u[$1]) } ?? 0
            let orthogonal = unit(u.indices.map { ($0 == index ? 1.0 : 0.0) - u[index] * u[$0] }, epsilon: epsilon).0
            let angle = alpha * Double.pi
            return zip(u, orthogonal).map { Float(cos(angle) * $0 + sin(angle) * $1) }
        }
        let angle = acos(dot)
        let denominator = sin(angle)
        let a = sin((1 - alpha) * angle) / denominator
        let b = sin(alpha * angle) / denominator
        return zip(u, v).map { Float(a * $0 + b * $1) }
    }

    private static func validate(_ features: [Float], _ weights: [Float]) throws {
        guard features.count == count, features.allSatisfy(\.isFinite),
              weights.count == groups, weights.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw PPFRFailure.message("SlerpFace 輸出格式錯誤")
        }
    }

    static func enroll(features: [Float], weights: [Float], explicitKey: [Float]? = nil,
                       explicitMask: [Bool]? = nil) throws -> SFTemplate {
        try validate(features, weights)
        guard explicitKey == nil || explicitKey?.count == count,
              explicitMask == nil || explicitMask?.count == count,
              explicitKey?.allSatisfy(\.isFinite) ?? true else {
            throw PPFRFailure.message("SlerpFace 測試 key 或 mask 格式錯誤")
        }

        var key = [Float]()
        var mask = explicitMask ?? Array(repeating: true, count: count)
        let median = weights.sorted()[groups / 2]
        var random = SystemRandomNumberGenerator()
        for group in 0..<groups {
            let base = group * width
            let values: [Double]
            if let explicitKey {
                values = explicitKey[base..<base + width].map(Double.init)
            } else {
                var entropy = [UInt32](repeating: 0, count: width)
                let status = entropy.withUnsafeMutableBytes {
                    SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
                }
                guard status == errSecSuccess else { throw PPFRFailure.message("無法生成 SlerpFace key") }
                var gaussian = [Double]()
                for offset in stride(from: 0, to: width, by: 2) {
                    let u = (Double(entropy[offset]) + 1) / 4_294_967_296
                    let v = Double(entropy[offset + 1]) / 4_294_967_296
                    let radius = sqrt(-2 * log(u))
                    gaussian.append(radius * cos(2 * .pi * v))
                    gaussian.append(radius * sin(2 * .pi * v))
                }
                values = gaussian
            }
            key += unit(values).0.map(Float.init)
            if explicitMask == nil {
                let dropCount = weights[group] < median ? 12 : 4
                let indices = Array(0..<width).shuffled(using: &random)
                for index in indices.prefix(dropCount) { mask[base + index] = false }
            }
        }
        let gallery = transformed(features, weights, key, mask, scaleByGalleryWeight: true)
        return SFTemplate(protected: gallery, key: key, mask: mask)
    }

    private static func transformed(_ features: [Float], _ weights: [Float], _ key: [Float],
                                    _ mask: [Bool], scaleByGalleryWeight: Bool) -> [Float] {
        var transformed = [Float]()
        transformed.reserveCapacity(count)
        for group in 0..<groups {
            let base = group * width
            let range = base..<base + width
            let alpha = max(0, min(1, 0.9 - Double(weights[group])))
            let row = rotate(Array(features[range]), Array(key[range]), alpha: alpha)
            let masked = zip(row, mask[range]).map { $1 ? Double($0) : 0 }
            let factor = scaleByGalleryWeight ? Double(weights[group]) : 1
            transformed += unit(masked).0.map { Float($0 * factor) }
        }
        return transformed
    }

    static func match(_ gallery: SFTemplate, features: [Float], weights: [Float]) throws -> Double {
        try validate(features, weights)
        guard gallery.protected.count == count, gallery.key.count == count, gallery.mask.count == count,
              gallery.protected.allSatisfy(\.isFinite), gallery.key.allSatisfy(\.isFinite) else {
            throw PPFRFailure.message("SlerpFace 範本損毀")
        }
        let query = transformed(features, weights, gallery.key, gallery.mask, scaleByGalleryWeight: false)
        let score = zip(query, gallery.protected).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
        return min(1, max(-1, score))
    }
}
