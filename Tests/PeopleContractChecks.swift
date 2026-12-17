import Foundation
import SQLite3

@main struct PeopleChecks {
    static func rejects(_ action: () throws -> Void) {
        do { try action(); fatalError("Expected rejection") } catch {}
    }
    static func main() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let db = OptiTagDatabase(databaseURL: url)
        var first = [Float](repeating: 0, count: 512); first[0] = 1
        var second = [Float](repeating: 0, count: 512); second[1] = 1
        try db.enrollFace(name: "Alice", tag: "朋友", embedding: first)
        rejects { try db.enrollFace(name: " alice ", tag: "朋友", embedding: second) }
        rejects { try db.enrollFace(name: "Other", tag: "朋友", embedding: first) }
        precondition(tryCount(db) == 1)
        try db.enrollFace(name: "Bob", tag: "朋友", embedding: second)
        let people = try db.fetchPersons()
        let alice = people.first { $0.name == "Alice" }!.id
        let bob = people.first { $0.name == "Bob" }!.id
        rejects { try db.updatePerson(id: bob, name: "ALICE", tag: "朋友") }
        rejects { try db.addSample(personID: bob, embedding: first) }
        try db.addSample(personID: alice, embedding: first)
        var samples = try db.fetchFaceSamples()
        precondition(samples.filter { $0.personID == alice }.count == 2)
        try db.deleteSample(id: samples.first { $0.personID == alice }!.id)
        try db.insertRecognitionLog(personId: alice, recognizedName: "Alice", tag: "朋友")
        try db.insertRecognitionLog(personId: alice, recognizedName: "Alice", tag: "朋友", eventKey: "device:event", sourceKey: "device:event:1:2")
        try db.insertRecognitionLog(personId: alice, recognizedName: "Alice", tag: "朋友", eventKey: "device:event", sourceKey: "device:event:1:2")
        let scopedLogs = try db.fetchRecentRecognitionLogs(limit: 100)
        precondition(scopedLogs.count == 2)
        try db.deleteEventRecognitionLogs(eventKey: "device:event")
        let remainingLogs = try db.fetchRecentRecognitionLogs(limit: 100)
        precondition(remainingLogs.count == 1)
        try db.deletePerson(id: alice)
        samples = try db.fetchFaceSamples()
        precondition(samples.allSatisfy { $0.personID != alice })
        let logs = try db.fetchRecentRecognitionLogs()
        precondition(logs[0].personId == nil && logs[0].name == "Alice")
        let unknown = try db.insertRecognitionLog(personId: nil, recognizedName: "未知人物", tag: "未標記", pendingFace: first)
        let pending = try db.fetchRecentRecognitionLogs().first { $0.id == unknown }
        precondition(pending?.canEnroll == true)
        try db.enrollRecognizedFace(logID: unknown, name: "Carol", tag: "朋友", folderID: nil)
        let linked = try db.fetchRecentRecognitionLogs().first { $0.id == unknown }
        precondition(linked?.name == "Carol" && linked?.personId != nil && linked?.canEnroll == false)
        let reused = try db.fetchFaceSamples().first { $0.name == "Carol" }
        precondition(reused?.embedding == first)
        rejects { try db.enrollRecognizedFace(logID: unknown, name: "Duplicate", tag: "朋友", folderID: nil) }
        try checkFolders()
        print("People contract checks passed: folder migration and persistence, normalized uniqueness, face collisions, rollback, edit, samples, cascade and historical logs")
    }
    static func checkFolders() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        var legacy: OpaquePointer?
        precondition(sqlite3_open(url.path, &legacy) == SQLITE_OK)
        precondition(sqlite3_exec(legacy, """
            CREATE TABLE persons (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
            tag TEXT NOT NULL DEFAULT '未標記', note TEXT, created_at TEXT NOT NULL);
            INSERT INTO persons (name, created_at) VALUES ('Legacy', '2026-01-01T00:00:00.000Z');
            """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(legacy)

        let db = OptiTagDatabase(databaseURL: url)
        let legacyPerson = try db.fetchPersons()[0]
        precondition(legacyPerson.folderID == nil)
        try db.createPersonFolder(name: " Friends ")
        rejects { try db.createPersonFolder(name: "friends") }
        let folder = try db.fetchPersonFolders()[0]
        var face = [Float](repeating: 0, count: 512)
        face[0] = 1
        try db.enrollFace(name: "Alice", tag: "朋友", embedding: face, folderID: folder.id)
        try db.updatePerson(id: legacyPerson.id, name: legacyPerson.name, tag: legacyPerson.tag, folderID: folder.id)
        let reopened = OptiTagDatabase(databaseURL: url)
        let grouped = try reopened.fetchPersons()
        precondition(grouped.count == 2 && grouped.allSatisfy { $0.folderID == folder.id })
        try reopened.updatePerson(id: legacyPerson.id, name: legacyPerson.name, tag: legacyPerson.tag, folderID: nil)
        let moved = try reopened.fetchPersons().first { $0.id == legacyPerson.id }
        precondition(moved?.name == "Legacy" && moved?.folderID == nil)
        try reopened.createPersonFolder(name: "Family")
        rejects { try reopened.renamePersonFolder(id: folder.id, name: "family") }
        try reopened.renamePersonFolder(id: folder.id, name: " Classmates ")
        let renamed = try reopened.fetchPersonFolders().first { $0.id == folder.id }
        precondition(renamed?.name == "Classmates")
        let alice = try reopened.fetchPersons().first { $0.name == "Alice" }
        precondition(alice?.folderID == folder.id)
        try reopened.deletePersonFolder(id: folder.id)
        let ungrouped = try reopened.fetchPersons()
        precondition(ungrouped.count == 2 && ungrouped.allSatisfy { $0.folderID == nil })
        let remainingFolders = try reopened.fetchPersonFolders()
        precondition(remainingFolders.map(\.name) == ["Family"])
        let samples = try reopened.fetchFaceSamples()
        precondition(samples.count == 1 && samples[0].name == "Alice")
    }

    static func tryCount(_ db: OptiTagDatabase) -> Int { (try! db.fetchPersons()).count }
}
