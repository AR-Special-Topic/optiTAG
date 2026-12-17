import SwiftUI
import PhotosUI

struct PeopleView: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var showsEnrollment = false
    @State private var deletingPerson: Person?
    @State private var people: [Person] = []
    @State private var error: String?
    @State private var folders: [PersonFolder] = []
    @State private var selectedFolder: PersonFolder?
    @State private var showsFolderEditor = false
    @State private var editingFolder: PersonFolder?
    @State private var deletingFolder: PersonFolder?
    @State private var folderName = ""

    private var visiblePeople: [Person] {
        people.filter { $0.folderID == selectedFolder?.id }
    }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.red) }
            if let selectedFolder {
                Button {
                    self.selectedFolder = nil
                } label: {
                    Label("返回人物資料庫", systemImage: "chevron.left")
                }
                Text(selectedFolder.name).font(.headline).accessibilityAddTraits(.isHeader)
            } else {
                Section("資料夾") {
                    Button {
                        folderName = ""
                        editingFolder = nil
                        showsFolderEditor = true
                    } label: {
                        Label("新增資料夾", systemImage: "folder.badge.plus")
                    }
                    ForEach(folders) { folder in
                        Button {
                            selectedFolder = folder
                        } label: {
                            Label(folder.name, systemImage: "folder")
                        }
                        .contextMenu {
                            Button("重新命名", systemImage: "pencil") {
                                folderName = folder.name
                                editingFolder = folder
                                showsFolderEditor = true
                            }
                            Button("刪除資料夾", systemImage: "trash", role: .destructive) {
                                deletingFolder = folder
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("刪除", systemImage: "trash") {
                                deletingFolder = folder
                            }
                            .tint(.red)
                        }
                    }
                }
            }
            if visiblePeople.isEmpty { Text("尚未新增人物").foregroundStyle(.secondary) }
            ForEach(visiblePeople) { person in
                NavigationLink {
                    PersonEditor(person: person, folders: folders, onSaved: reload)
                } label: {
                    VStack(alignment: .leading) { Text(person.name); Text(person.tag).font(.caption).foregroundStyle(.secondary) }
                }
                .contextMenu {
                    Button("刪除人物", systemImage: "trash", role: .destructive) {
                        deletingPerson = person
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                showsEnrollment = true
            } label: {
                Label("新增人物", systemImage: "person.badge.plus")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .alert("刪除人物？", isPresented: Binding(
            get: { deletingPerson != nil },
            set: { if !$0 { deletingPerson = nil } }
        ), presenting: deletingPerson) { person in
            Button("取消", role: .cancel) {}
            Button("刪除", role: .destructive) {
                do {
                    try OptiTagDatabase.shared.deletePerson(id: person.id)
                    reload()
                } catch { self.error = error.localizedDescription }
            }
        } message: { person in
            Text("將刪除「\(person.name)」及其登錄特徵。")
        }
        .alert(editingFolder == nil ? "新增資料夾" : "重新命名資料夾", isPresented: $showsFolderEditor) {
            TextField("資料夾名稱", text: $folderName)
            Button("取消", role: .cancel) {}
            Button(editingFolder == nil ? "新增" : "儲存") {
                do {
                    if let editingFolder {
                        try OptiTagDatabase.shared.renamePersonFolder(id: editingFolder.id, name: folderName)
                    } else {
                        try OptiTagDatabase.shared.createPersonFolder(name: folderName)
                    }
                    reload()
                } catch { self.error = error.localizedDescription }
            }
        }
        .alert("刪除資料夾？", isPresented: Binding(
            get: { deletingFolder != nil },
            set: { if !$0 { deletingFolder = nil } }
        ), presenting: deletingFolder) { folder in
            Button("取消", role: .cancel) {}
            Button("刪除", role: .destructive) {
                do {
                    try OptiTagDatabase.shared.deletePersonFolder(id: folder.id)
                    reload()
                } catch { self.error = error.localizedDescription }
            }
        } message: { folder in
            Text("刪除「\(folder.name)」後，裡面的人物會移回人物資料庫首頁。")
        }
        .onAppear(perform: reload)
        .sheet(isPresented: $showsEnrollment, onDismiss: reload) {
            PeopleEnrollmentView(viewModel: viewModel, folders: folders)
        }
        .onChange(of: viewModel.enrollmentRevision) { _, _ in reload() }
    }

    private func reload() {
        do {
            folders = try OptiTagDatabase.shared.fetchPersonFolders()
            people = try OptiTagDatabase.shared.fetchPersons().sorted {
                $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct PeopleEnrollmentView: View {
    @ObservedObject var viewModel: MainViewModel
    let folders: [PersonFolder]
    @State private var folderID: Int64?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var inputFocused: Bool
    @State private var photos: [PhotosPickerItem] = []
    @State private var index = 0
    @State private var importedCount = 0
    @State private var photoData: Data?
    @State private var preview: UIImage?
    @State private var name = ""
    @State private var tag = ""
    @State private var isLoading = false
    @State private var feedback: String?

    private var currentPhoto: PhotosPickerItem? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if photos.isEmpty {
                    Section {
                        PhotosPicker(selection: $photos, maxSelectionCount: nil, selectionBehavior: .ordered, matching: .images) {
                            Label("選擇照片", systemImage: "photo.on.rectangle")
                        }
                    } footer: {
                        Text("可一次選取多張照片。每張請使用單人正面照，匯入時逐張填寫姓名與標籤。")
                    }
                } else if currentPhoto != nil {
                    Section("第 \(index + 1) 張，共 \(photos.count) 張") {
                        if isLoading {
                            ProgressView("正在讀取照片…")
                        }
                        if let preview {
                            Image(uiImage: preview)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 220)
                                .accessibilityLabel("人物照片預覽")
                        }
                        TextField("人物姓名", text: $name).focused($inputFocused)
                        TextField("標籤（選填，例如朋友、同學）", text: $tag).focused($inputFocused)
                        PersonFolderPicker(folders: folders, selection: $folderID)
                        Button(viewModel.isEnrolling ? "建立特徵中…" : "匯入這張照片", action: enroll)
                            .disabled(isLoading || photoData == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isEnrolling)
                        Button("略過這張照片", action: advance)
                            .disabled(viewModel.isEnrolling)
                        if let feedback {
                            Text(feedback).foregroundStyle(.red)
                        }
                    }
                } else {
                    Section("處理完成") {
                        Text("已匯入 \(importedCount) 張，略過 \(photos.count - importedCount) 張。")
                        Button("完成") { dismiss() }
                    }
                }
            }
            .disabled(viewModel.isEnrolling)
            .navigationTitle("新增人物")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }.disabled(viewModel.isEnrolling)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { inputFocused = false }
                }
            }
        }
        .interactiveDismissDisabled(viewModel.isEnrolling)
        .task(id: photos.isEmpty ? nil : index) { await loadPhoto() }
    }

    private func loadPhoto() async {
        guard let currentPhoto else { return }
        isLoading = true
        defer { if !Task.isCancelled { isLoading = false } }
        do {
            guard let data = try await currentPhoto.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                throw PersonError.message("無法讀取這張照片")
            }
            try Task.checkCancellation()
            photoData = data
            preview = image
        } catch {
            guard !Task.isCancelled else { return }
            feedback = "照片讀取失敗：\(error.localizedDescription)"
        }
    }

    private func enroll() {
        guard let photoData else { return }
        inputFocused = false
        feedback = nil
        viewModel.enroll(data: photoData, name: name, tag: tag, folderID: folderID) { result in
            switch result {
            case .success:
                importedCount += 1
                advance()
            case .failure(let error):
                feedback = error.localizedDescription
            }
        }
    }

    private func advance() {
        inputFocused = false
        photoData = nil
        preview = nil
        feedback = nil
        name = ""
        tag = ""
        folderID = nil
        isLoading = false
        index += 1
    }
}

struct PersonFolderPicker: View {
    let folders: [PersonFolder]
    @Binding var selection: Int64?

    var body: some View {
        Picker("資料夾", selection: $selection) {
            Text("預設").tag(nil as Int64?)
            ForEach(folders) { folder in
                Text(folder.name).tag(Optional(folder.id))
            }
        }
    }
}

private struct PersonEditor: View {
    let person: Person
    let folders: [PersonFolder]
    let onSaved: () -> Void
    @State private var folderID: Int64?
    @State private var name = ""
    @State private var tag = ""
    @State private var photo: PhotosPickerItem?
    @State private var samples: [OptiTagDatabase.FaceSample] = []
    @State private var message = ""
    @State private var busy = false
    @FocusState private var focused: Bool
    private let worker = RecognitionWorker()
    var body: some View {
        Form {
            Section("人物") {
                TextField("姓名", text: $name).focused($focused)
                TextField("標籤", text: $tag).focused($focused)
                PersonFolderPicker(folders: folders, selection: $folderID)
                Button("儲存") {
                    focused = false
                    do {
                        try OptiTagDatabase.shared.updatePerson(id: person.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), tag: tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未標記" : tag.trimmingCharacters(in: .whitespacesAndNewlines), folderID: folderID)
                        onSaved()
                        message = "已儲存"; reload()
                    } catch { message = error.localizedDescription }
                }.disabled(busy)
            }
            Section("登錄特徵（原始照片不保存）") {
                ForEach(Array(samples.enumerated()), id: \.element.id) { index, _ in Text("登錄照片特徵 \(index + 1)") }
                    .onDelete { indices in
                        do { for index in indices { try OptiTagDatabase.shared.deleteSample(id: samples[index].id) }; reload() }
                        catch { message = error.localizedDescription }
                    }
                PhotosPicker("新增登錄照片", selection: $photo, matching: .images).disabled(busy)
                Text("可刪除個別特徵；沒有特徵時，此人物不參與辨識。").font(.caption)
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message) }
        }
        .navigationTitle("編輯人物")
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { focused = false } } }
        .onAppear { name = person.name; tag = person.tag; folderID = person.folderID; reload() }
        .task(id: photo) {
            guard let photo else { return }
            busy = true
            do {
                guard let data = try await photo.loadTransferable(type: Data.self) else { throw PersonError.message("無法讀取照片") }
                worker.embedding(from: data) { result in
                    defer { busy = false; self.photo = nil }
                    do { try OptiTagDatabase.shared.addSample(personID: person.id, embedding: result.get()); message = "已新增照片特徵"; reload() }
                    catch { message = error.localizedDescription }
                }
            } catch { message = error.localizedDescription; busy = false; self.photo = nil }
        }
    }
    private func reload() { samples = (try? OptiTagDatabase.shared.fetchFaceSamples().filter { $0.personID == person.id }) ?? [] }
}

struct RecognitionEnrollmentView: View {
    @ObservedObject var viewModel: MainViewModel
    let log: RecognitionLog
    @Environment(\.dismiss) private var dismiss
    @State private var folders: [PersonFolder] = []
    @State private var folderID: Int64?
    @State private var name = ""
    @State private var tag = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("人物姓名", text: $name)
                    TextField("標籤（選填）", text: $tag)
                    PersonFolderPicker(folders: folders, selection: $folderID)
                } footer: {
                    Text("會使用這次辨識擷取的人臉特徵。儲存後可到人物資料庫補登其他照片。")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("新增人物")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        do {
                            try viewModel.enrollFromRecognition(log, name: name, tag: tag, folderID: folderID)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                do { folders = try OptiTagDatabase.shared.fetchPersonFolders() }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
