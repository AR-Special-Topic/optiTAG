import Foundation

struct Person: Identifiable, Equatable {
    let id: Int64
    var name: String
    var tag: String
    var note: String?
    var createdAt: Date
    var folderID: Int64? = nil
}

struct PersonFolder: Identifiable, Equatable {
    let id: Int64
    let name: String
}
