import SwiftUI
import PhotosUI
import Combine

final class RecognitionBenchmarkViewModel: ObservableObject {
    @Published var backend: FaceRecognitionEngine.Backend = .coreML {
        didSet { if !isRunning { clearResults() } }
    }
    @Published private(set) var imageData: Data?
    @Published private(set) var isLoadingPhoto = false
    @Published private(set) var isRunning = false
    @Published private(set) var loadMilliseconds: Double?
    @Published private(set) var milliseconds: [Double] = []
    @Published private(set) var message: String?

    private let queue = DispatchQueue(label: "optiTAG.benchmark", qos: .userInitiated)
    private var cancellation: BenchmarkCancellation?
    private var photoRequest = UUID()
    private var runID = UUID()

    var statistics: BenchmarkStatistics? {
        guard milliseconds.count == RecognitionBenchmark.iterations else { return nil }
        return BenchmarkStatistics(milliseconds: milliseconds)
    }

    @MainActor
    func loadPhoto(_ photo: PhotosPickerItem?) async {
        let request = UUID()
        photoRequest = request
        imageData = nil
        clearResults()
        guard let photo else { isLoadingPhoto = false; return }
        isLoadingPhoto = true
        defer { if photoRequest == request { isLoadingPhoto = false } }
        do {
            guard let data = try await photo.loadTransferable(type: Data.self),
                  let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
                throw FaceRecognitionEngine.Failure.invalidImage
            }
            guard !Task.isCancelled, photoRequest == request else { return }
            imageData = data
        } catch {
            guard !Task.isCancelled, photoRequest == request else { return }
            message = "照片讀取失敗：\(error.localizedDescription)"
        }
    }

    func start() {
        guard !isRunning, !isLoadingPhoto, let data = imageData else { return }
        clearResults()
        isRunning = true
        let token = BenchmarkCancellation()
        cancellation = token
        let id = UUID()
        runID = id
        let backend = self.backend
        queue.async { [weak self] in
            let result = Result {
                try RecognitionBenchmark.run(cancellation: token, makeOperation: {
                    let engine = try FaceRecognitionEngine(backend: backend)
                    return { _ = try engine.embedding(from: data) }
                }, event: { event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runID == id else { return }
                        switch event {
                        case .loaded(let elapsed): self.loadMilliseconds = elapsed
                        case .iteration(let elapsed): self.milliseconds.append(elapsed)
                        }
                    }
                })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runID == id else { return }
                self.isRunning = false
                self.cancellation = nil
                switch result {
                case .failure(let error): self.message = "測試失敗：\(error.localizedDescription)"
                case .success:
                    self.message = self.statistics == nil ? "測試已停止，已完成 \(self.milliseconds.count) / 20 次" : "已完成 20 次測試"
                }
            }
        }
    }

    func stop() {
        photoRequest = UUID()
        isLoadingPhoto = false
        cancellation?.cancel()
    }

    private func clearResults() {
        loadMilliseconds = nil
        milliseconds = []
        message = nil
    }

    deinit { cancellation?.cancel() }
}

struct RecognitionBenchmarkView: View {
    @StateObject private var model = RecognitionBenchmarkViewModel()
    @State private var selectedPhoto: PhotosPickerItem?

    var body: some View {
        List {
            Section("測試圖片") {
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label(model.imageData == nil ? "選擇單人人臉照片" : "更換照片", systemImage: "photo")
                }
                .disabled(model.isRunning)
                if model.isLoadingPhoto { ProgressView("讀取照片中…") }
                if let data = model.imageData, let image = UIImage(data: data) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                }
                Text("請選擇恰好一張清楚人臉的照片。照片與測試結果僅暫存於記憶體。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("buffalo_s 效能測試") {
                Picker("執行引擎", selection: $model.backend) {
                    ForEach(FaceRecognitionEngine.Backend.allCases) { backend in
                        Text(backend.title).tag(backend)
                    }
                }
                .disabled(model.isRunning)
                Text("Core ML 使用轉換後的偵測與辨識模型，運算單元由系統選擇；不代表一定在 Neural Engine 執行。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("開始 20 次測試") { model.start() }
                    .disabled(model.imageData == nil || model.isLoadingPhoto || model.isRunning)
                if model.isRunning {
                    ProgressView(value: Double(model.milliseconds.count), total: 20)
                    Text(model.loadMilliseconds == nil ? "載入模型中…" : "已完成 \(model.milliseconds.count) / 20 次")
                }
                Text("每次包含圖片解碼、前處理、人臉偵測、對齊、特徵提取與正規化。不含模型載入、相簿讀取、人物比對與畫面更新。無額外暖機，首輪納入統計。")
                    .font(.caption).foregroundStyle(.secondary)
                if let message = model.message { Text(message) }
            }
            if let load = model.loadMilliseconds {
                Section("模型初始化") { metric("模型載入時間", load) }
            }
            if let stats = model.statistics {
                Section("20 次統計") {
                    metric("累計耗時", stats.total)
                    metric("平均", stats.mean)
                    metric("中位數", stats.median)
                    metric("最短", stats.minimum)
                    metric("最長", stats.maximum)
                    metric("母體標準差", stats.standardDeviation)
                }
            }
            if !model.milliseconds.isEmpty {
                Section("每輪耗時") {
                    ForEach(Array(model.milliseconds.enumerated()), id: \.offset) { index, elapsed in
                        metric(index == 0 ? "第 1 次（首輪）" : "第 \(index + 1) 次", elapsed)
                    }
                }
            }
        }
        .navigationTitle("效能測試")
        .task(id: selectedPhoto) { await model.loadPhoto(selectedPhoto) }
        .onDisappear { model.stop() }
    }

    private func metric(_ title: String, _ value: Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(String(format: "%.2f ms", value)).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
