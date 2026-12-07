import SwiftUI
import UniformTypeIdentifiers

struct PPFRBenchView: View {
    @ObservedObject var ble: BLEManager
    @ObservedObject var session: PPFRSession
    @AppStorage("optiTAG.ppfr.mode") private var mode = PPFRMode.rgb
    @State private var sample = 0
    @State private var repetitions = 1
    @State private var syntheticGallery = 100
    @State private var syntheticResult = ""
    @State private var syntheticBusy = false
    @State private var seed = 1001
    @State private var enrollment: Int64?
    @State private var people = [Person]()
    @State private var job: Task<Void, Never>?
    @State private var progress = ""
    @State private var exportData = Data()
    @State private var exportType = UTType.json
    @State private var exporting = false

    var body: some View {
        Form {
            Section("裝置") {
                if !ble.isConnected {
                    Button("掃描 ESP32") { ble.scan() }
                    ForEach(ble.devices) { device in
                        Button(device.name) { ble.connect(to: device) }
                    }
                }
                Button("讀取 PPFR 裝置能力") { session.queryCapabilities() }
                    .disabled(!ble.canCapture)
                Text(session.status)
            }
            Section("辨識模式") {
                Picker("模式", selection: $mode) {
                    ForEach(PPFRMode.allCases) { Text($0.title).tag($0) }
                }
                if mode != .rgb {
                    Text("EXPERIMENTAL · ACCURACY_GATE_FAIL").font(.footnote)
                    Picker("Validation 參考 seed", selection: $seed) {
                        ForEach([1001,1002,1003], id: \.self) { Text(String($0)).tag($0) }
                    }
                }
                Text("PRIVACY_UNVERIFIED").font(.footnote)
                Picker("來源", selection: $sample) {
                    Text("OV3660 即時拍攝").tag(0)
                    ForEach(1...28, id: \.self) { Text("SD Easy \($0)").tag($0) }
                }
                Picker("註冊對象", selection: $enrollment) {
                    Text("辨識模式").tag(nil as Int64?)
                    ForEach(people) { person in Text(person.name).tag(Optional(person.id)) }
                }
            }.disabled(job != nil)
            Section("量測") {
                Stepper("重複 \(repetitions) 次", value: $repetitions, in: 1...20)
                    .disabled(job != nil)
                Button(enrollment == nil ? "執行單一來源" : "註冊此模式人臉") {
                    start(samples: [UInt16(sample)])
                }.disabled(!ready)
                Button("重播 28 張 Easy") { start(samples: (1...28).map(UInt16.init)) }
                    .disabled(!ready || enrollment != nil)
                if job != nil {
                    Button("停止後續請求", role: .cancel) { job?.cancel() }
                }
                if !progress.isEmpty { Text(progress) }
                if let result = session.lastResult { Text(result) }
                if let latest = session.rows.last {
                    Text("最近請求 \(latest.request) · \(latest.status)")
                    if let score = latest.faces.first?.score {
                        Text("Top-1 分數 \(score, format: .number.precision(.fractionLength(4)))")
                    }
                }
                Text("已記錄 \(session.rows.count) 筆")
                Button("匯出 JSON") { export(.json) }.disabled(session.rows.isEmpty)
                Button("匯出 CSV") { export(.commaSeparatedText) }.disabled(session.rows.isEmpty)
            }
            Section("合成 Gallery 比對延遲") {
                Picker("範本數", selection: $syntheticGallery) {
                    ForEach([10,50,100,500,1000], id: \.self) { Text(String($0)).tag($0) }
                }.disabled(syntheticBusy)
                Button("量測合成比對") { measureSyntheticGallery() }
                    .disabled(syntheticBusy || job != nil)
                if !syntheticResult.isEmpty { Text(syntheticResult) }
            }
        }
        .navigationTitle("PPFR 辨識與量測")
        .onAppear {
            do { people = try OptiTagDatabase.shared.fetchPersons() }
            catch { progress = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: PPFRExport(data: exportData),
                      contentType: exportType, defaultFilename: "PPFR-benchmark") {
            if case .failure(let error) = $0 { progress = error.localizedDescription }
        }
    }

    private var ready: Bool { ble.canCapture && session.capabilities != nil && job == nil }

    private func start(samples: [UInt16]) {
        let selectedMode = mode
        let person = enrollment
        let rounds = person == nil ? repetitions : 1
        let referenceSeed = seed
        job = Task {
            defer { job = nil }
            var successes = 0
            var errors = 0
            for _ in 0..<rounds {
                for id in samples {
                    if Task.isCancelled { return }
                    progress = "處理中 \(successes + errors + 1) / \(samples.count * rounds)"
                    do {
                        try await session.capture(mode: selectedMode, sample: id, seed: referenceSeed, enroll: person)
                        successes += 1
                    } catch {
                        errors += 1
                        progress = error.localizedDescription
                        if !ble.isConnected { return }
                    }
                }
            }
            progress = "完成 \(successes) 筆，請求錯誤 \(errors) 筆"
        }
    }

    private func measureSyntheticGallery() {
        let selected = mode
        let count = syntheticGallery
        syntheticBusy = true
        Task {
            defer { syntheticBusy = false }
            do {
                let elapsed = try await Task.detached(priority: .userInitiated) {
                    try PPFRMatching.syntheticMilliseconds(mode: selected, size: count)
                }.value
                syntheticResult = "Mode \(selected.rawValue) · \(count) 個合成範本 · \(String(format: "%.2f", elapsed)) ms"
            } catch { syntheticResult = error.localizedDescription }
        }
    }

    private func export(_ type: UTType) {
        do {
            if type == .json {
                exportData = try JSONEncoder().encode(session.rows)
            } else {
                func field(_ value: String) -> String {
                    "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                var rows = ["request,event,mode,sample,elapsed_ms,status,face,bytes,chunks,transfer_ms,inference_ms,matching_ms,score"]
                for request in session.rows {
                    let common = [String(request.request), request.event.map { String($0) } ?? "", request.mode,
                                  String(request.sample), request.elapsedMS.map { String($0) } ?? "", request.status]
                    if request.faces.isEmpty { rows.append((common + Array(repeating: "", count: 7)).map(field).joined(separator: ",")) }
                    for face in request.faces {
                        let values = [String(face.face), String(face.bytes), String(face.chunks), String(face.transferMS),
                                      face.inferenceMS.map { String($0) } ?? "", face.matchingMS.map { String($0) } ?? "",
                                      face.score.map { String($0) } ?? ""]
                        rows.append((common + values).map(field).joined(separator: ","))
                    }
                }
                exportData = Data(rows.joined(separator: "\n").utf8)
            }
            exportType = type
            exporting = true
        } catch { progress = error.localizedDescription }
    }
}

private struct PPFRExport: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
