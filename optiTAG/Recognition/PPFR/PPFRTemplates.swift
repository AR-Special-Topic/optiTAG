import Foundation
import Security

struct PPFRStoredTemplate {
    let id: String
    let personID: Int64
    let values: [Float]
    let mask: [Bool]?
}

enum PPFRKeychain {
    private static let service = "optiTAG.ppfr.template"

    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: id]
    }

    static func insert(_ id: String, key: [Float]) throws {
        var item = query(id)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = PPFRFloatBytes.encode(key)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw PPFRFailure.message("無法將 SlerpFace key 儲存到 Keychain")
        }
    }

    static func load(_ id: String) throws -> [Float] {
        var item = query(id)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count == SlerpFace.count * 4 else {
            throw PPFRFailure.message("SlerpFace 範本缺少對應的 Keychain key")
        }
        return PPFRFloatBytes.decode(data)
    }

    static func delete(_ id: String) -> Bool {
        let status = SecItemDelete(query(id) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

enum PPFRFloatBytes {
    static func encode(_ vector: [Float]) -> Data {
        var bytes = Data(capacity: vector.count * 4)
        for value in vector { bytes.appendLE(value.bitPattern) }
        return bytes
    }

    static func decode(_ bytes: Data) -> [Float] {
        stride(from: 0, to: bytes.count, by: 4).map { Float(bitPattern: bytes.uint32LE(at: $0)) }
    }
}

enum PPFRMatching {
    struct Result: Sendable {
        let personID: Int64
        let score: Double
    }

    static func scores(_ inference: PPFROutput, gallery: [PPFRStoredTemplate]) throws -> [Result] {
        var ranked = [Int64: Double]()
        for candidate in gallery {
            let score: Double
            switch inference {
            case .embedding(let query):
                guard candidate.values.count == 512 else { throw PPFRFailure.message("Embedding 範本格式錯誤") }
                let probe = SlerpFace.unit(query.map(Double.init)).0
                let target = SlerpFace.unit(candidate.values.map(Double.init)).0
                score = min(1, max(-1, zip(probe, target).reduce(0.0) { $0 + $1.0 * $1.1 }))
            case .groups(let features, let weights):
                guard let mask = candidate.mask else { throw PPFRFailure.message("SlerpFace 範本缺少 mask") }
                let key = try PPFRKeychain.load(candidate.id)
                let protected = SFTemplate(protected: candidate.values, key: key, mask: mask)
                score = try SlerpFace.match(protected, features: features, weights: weights)
            }
            ranked[candidate.personID] = max(ranked[candidate.personID] ?? -1, score)
        }
        return ranked.map { Result(personID: $0.key, score: $0.value) }
            .sorted { $0.score == $1.score ? $0.personID < $1.personID : $0.score > $1.score }
    }
}

extension PPFRMatching {
    static func syntheticMilliseconds(mode: PPFRMode, size: Int) throws -> Double {
        var random = SystemRandomNumberGenerator()
        let dimension = mode.isSlerp ? SlerpFace.count : 512
        func vector() -> [Float] {
            (0..<dimension).map { _ in Float.random(in: -1...1, using: &random) }
        }
        let query = vector()
        var gallery = [[Float]]()
        var protected = [SFTemplate]()
        let weights = [Float](repeating: 1 / Float(SlerpFace.groups), count: SlerpFace.groups)
        for _ in 0..<size {
            if mode.isSlerp { protected.append(try SlerpFace.enroll(features: vector(), weights: weights)) }
            else { gallery.append(SlerpFace.unit(vector().map(Double.init)).0.map(Float.init)) }
        }
        let start = DispatchTime.now().uptimeNanoseconds
        if mode.isSlerp {
            for template in protected { _ = try SlerpFace.match(template, features: query, weights: weights) }
        } else {
            let normalized = SlerpFace.unit(query.map(Double.init)).0
            var scores = [Double]()
            for template in gallery {
                scores.append(zip(normalized, template).reduce(0.0) { $0 + $1.0 * Double($1.1) })
            }
            guard scores.count == size, scores.allSatisfy(\.isFinite) else { throw PPFRFailure.message("合成 gallery 異常") }
        }
        return PPFRModel.elapsed(start)
    }
}
