import Combine
import Foundation

struct PPFRBenchmarkRow: Codable {
    let request: UInt32
    var event: UInt32?
    let mode: String
    let sample: UInt16
    var acceptedMS: Double?
    var elapsedMS: Double?
    var status = "waiting"
    var faces = [PPFRFaceRow]()
}

struct PPFRFaceRow: Codable {
    let face: UInt16
    let bytes: Int
    let chunks: Int
    let transferMS: Double
    let firstChunkMS: Double?
    let lastChunkMS: Double?
    let payloadVerifiedMS: Double
    let payloadAckMS: Double
    let firmwareUS: [UInt32?]?
    var decodeMS: Double?
    var modelLoadMS: Double?
    var inferenceMS: Double?
    var matchingMS: Double?
    var databaseMS: Double?
    var recognitionAckMS: Double?
    var result: String?
    var score: Double?
    var scores: [Double] = []
}

@MainActor final class PPFRSession: ObservableObject {
    @Published private(set) var status = "請先連線 ESP32"
    @Published private(set) var capabilities: UInt16?
    @Published private(set) var active = false
    @Published private(set) var rows = [PPFRBenchmarkRow]()
    @Published private(set) var lastResult: String?
    private weak var ble: BLEManager?
    private let provider = PPFRModel()
    private let database = OptiTagDatabase.shared
    private var pending: Pending?
    private var timeout: Task<Void, Never>?
    private var capabilitiesRequest: UInt32?

    private final class Pending {
        var row: PPFRBenchmarkRow
        let mode: PPFRMode
        let seed: Int
        let enroll: Int64?
        let start = DispatchTime.now().uptimeNanoseconds
        let waiter: CheckedContinuation<Void, Error>
        var transfers = [UInt32: PPFRTransfer]()
        var metrics = [UInt32: [UInt32?]]()
        var done = [UInt32: UInt8]()
        var processing = Set<UInt32>()

        init(id: UInt32, mode: PPFRMode, sample: UInt16, seed: Int, enroll: Int64?,
             waiter: CheckedContinuation<Void, Error>) {
            self.row = PPFRBenchmarkRow(request: id, mode: mode.rawValue, sample: sample)
            self.mode = mode
            self.seed = seed
            self.enroll = enroll
            self.waiter = waiter
        }
    }

    init(ble: BLEManager) { self.ble = ble }

    func queryCapabilities() {
        guard let ble else { return }
        let request = ble.nextPPFRRequestID()
        capabilitiesRequest = request
        do {
            try ble.writePPFR(.ppfrGetCapabilities, request: request)
            status = "讀取裝置能力"
        } catch { status = error.localizedDescription }
    }

    func disconnected() {
        capabilities = nil
        capabilitiesRequest = nil
        finish(error: PPFRFailure.message("BLE 已中斷"))
    }

    func capture(mode: PPFRMode, sample: UInt16, seed: Int, enroll: Int64? = nil) async throws {
        guard let ble, let maximum = capabilities, sample <= maximum, pending == nil else {
            throw PPFRFailure.message("請讀取裝置能力並等待上一筆完成")
        }
        let request = ble.nextPPFRRequestID()
        try await withCheckedThrowingContinuation { waiter in
            pending = Pending(id: request, mode: mode, sample: sample, seed: seed, enroll: enroll, waiter: waiter)
            active = true
            var data = Data([1, mode.wireID, sample == 0 ? 0 : 1, 1])
            data.appendLE(sample)
            data.appendLE(UInt16(0))
            do {
                try ble.writePPFR(.ppfrRequest, request: request, payload: data)
                status = "等待裝置處理"
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(90))
                    guard !Task.isCancelled else { return }
                    self?.finish(error: PPFRFailure.message("辨識請求逾時"))
                }
            } catch { finish(error: error) }
        }
    }

    private func finish(error: Error? = nil) {
        defer { active = false }
        guard let work = pending else { return }
        pending = nil
        timeout?.cancel()
        timeout = nil
        work.row.elapsedMS = PPFRModel.elapsed(work.start)
        if let error {
            work.row.status = error.localizedDescription
            status = error.localizedDescription
            work.waiter.resume(throwing: error)
        } else {
            status = work.row.status
            work.waiter.resume()
        }
        rows.append(work.row)
    }

    func receive(_ packet: Packet) {
        let header = packet.header
        let data = packet.payload
        if header.messageType == .ppfrCapabilities, header.requestID == capabilitiesRequest {
            if data.count == 6, data[0] == 1, data[1] == 0x0f, data.uint16LE(at: 2) == 3 {
                capabilities = data.uint16LE(at: 4)
                status = "已連線 · PPFR v1 · 四種模式"
            } else { status = "裝置能力與 PPFR v1 不相容" }
            return
        }
        guard let work = pending, header.requestID == work.row.request else { return }
        let face = header.reserved
        let validFace = (header.reserved >> 16) > (header.reserved & 0xffff)
        if header.messageType == .ppfrAccepted {
            guard work.row.event == nil, header.imageID != 0 else { return }
            work.row.event = header.imageID
            work.row.acceptedMS = PPFRModel.elapsed(work.start)
            return
        }
        if header.messageType == .ppfrError, header.imageID == 0 || header.imageID == work.row.event {
            let code = data.count == 2 ? String(data.uint16LE(at: 0)) : "格式錯誤"
            if face == UInt32.max { finish(error: PPFRFailure.message("ESP32 請求錯誤 \(code)")) }
            else { status = "人臉 \(face & 0xffff) 處理錯誤 \(code)" }
            return
        }
        guard let event = work.row.event, event == header.imageID else { return }
        do {
            switch header.messageType {
            case .ppfrMetrics:
                guard validFace, data.count == 40 else { return }
                work.metrics[face] = stride(from: 0, to: 40, by: 4).map {
                    let value = data.uint32LE(at: $0)
                    return value == UInt32.max ? nil : value
                }
            case .ppfrBegin:
                guard validFace, header.flags == 1 else { return }
                work.transfers[face] = try PPFRTransfer(metadata: data, profile: work.mode.profile)
                status = "接收人臉資料"
            case .ppfrChunk:
                guard header.flags == 1 else { return }
                try work.transfers[face]?.add(packet)
            case .ppfrEnd:
                guard header.flags == 1, let transfer = work.transfers.removeValue(forKey: face) else { return }
                let payload = try transfer.finish(metadata: data)
                let verified = PPFRModel.elapsed(work.start)
                var checksum = Data()
                checksum.appendLE(transfer.crc)
                try ble?.writePPFR(.ppfrPayloadAck, request: work.row.request, event: event, face: face, payload: checksum)
                if let done = work.done[face] {
                    try ble?.writePPFR(.ppfrDone, request: work.row.request, event: event, face: face, payload: Data([done]))
                    return
                }
                guard work.processing.insert(face).inserted else { return }
                let row = PPFRFaceRow(face: UInt16(truncatingIfNeeded: face), bytes: payload.count,
                                      chunks: transfer.chunks.count, transferMS: PPFRModel.elapsed(transfer.beganAt),
                                      firstChunkMS: transfer.firstChunkAt.map { Double($0 - work.start) / 1e6 },
                                      lastChunkMS: transfer.lastChunkAt.map { Double($0 - work.start) / 1e6 },
                                      payloadVerifiedMS: verified, payloadAckMS: PPFRModel.elapsed(work.start),
                                      firmwareUS: work.metrics[face])
                Task { await process(payload, work: work, face: face, event: event, row: row) }
            case .ppfrComplete:
                guard data.count == 4 else { throw ProtocolValidationError.invalidLength }
                let delivered = data.uint16LE(at: 0)
                let failed = data.uint16LE(at: 2)
                work.row.status = failed > 0 ? "完成，\(failed) 張失敗" : delivered == 0 ? "未偵測到人臉" : "辨識完成"
                finish()
            default: break
            }
        } catch {
            work.transfers.removeValue(forKey: face)
            status = error.localizedDescription
        }
    }

    private func process(_ payload: Data, work: Pending, face: UInt32, event: UInt32, row initial: PPFRFaceRow) async {
        var row = initial
        var ack: UInt8 = 3
        do {
            let assets = try PPFRModelAssets.load()
            let namespace = try assets.namespace(work.mode)
            let inference = try await provider.predict(payload, mode: work.mode)
            guard pending === work else { return }
            row.decodeMS = inference.decodeMS
            row.modelLoadMS = inference.loadMS
            row.inferenceMS = inference.inferenceMS
            if let person = work.enroll {
                guard face >> 16 == 1 else { throw PPFRFailure.message("註冊影像需恰有一張人臉") }
                let start = DispatchTime.now().uptimeNanoseconds
                try database.insertPPFRTemplate(person: person, namespace: namespace, inference: inference.output)
                row.databaseMS = PPFRModel.elapsed(start)
                row.result = "已註冊此模式"
                ack = 0
            } else {
                let start = DispatchTime.now().uptimeNanoseconds
                let gallery = try database.fetchPPFRTemplates(namespace)
                let people = try database.fetchPersons()
                row.databaseMS = PPFRModel.elapsed(start)
                if gallery.isEmpty {
                    row.result = "此模式需先註冊人臉"
                    ack = 1
                } else {
                    let threshold = try assets.threshold(work.mode, seed: work.seed)
                    let start = DispatchTime.now().uptimeNanoseconds
                    let ranked = try PPFRMatching.scores(inference.output, gallery: gallery)
                    row.matchingMS = PPFRModel.elapsed(start)
                    row.scores = Array(ranked.prefix(5).map(\.score))
                    var recognizedPerson: Person?
                    if let best = ranked.first {
                        row.score = best.score
                        if best.score >= threshold, let person = people.first(where: { $0.id == best.personID }) {
                            row.result = person.name
                            recognizedPerson = person
                            ack = 0
                        }
                    }
                    if row.result == nil { row.result = "未知"
                        ack = 1
                    }
                    let recordedAt = DispatchTime.now().uptimeNanoseconds
                    let source = ble.map { "ppfr:\($0.exportDeviceID):\($0.connectionGeneration):\(event):\(work.row.request):\(face)" }
                    try database.insertRecognitionLog(personId: recognizedPerson?.id, recognizedName: row.result ?? "未知",
                                                      tag: recognizedPerson?.tag ?? work.mode.rawValue,
                                                      confidence: row.score, sourceKey: source)
                    row.databaseMS = (row.databaseMS ?? 0) + PPFRModel.elapsed(recordedAt)
                }
            }
        } catch { row.result = error.localizedDescription }
        guard pending === work else { return }
        work.done[face] = ack
        work.processing.remove(face)
        lastResult = row.result
        do {
            try ble?.writePPFR(.ppfrDone, request: work.row.request, event: event, face: face, payload: Data([ack]))
            row.recognitionAckMS = PPFRModel.elapsed(work.start)
        } catch { status = error.localizedDescription }
        work.row.faces.append(row)
    }
}
