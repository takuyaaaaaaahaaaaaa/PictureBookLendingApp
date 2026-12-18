import Foundation
import Observation

struct Record: Codable, Identifiable {
    let id: UUID
    let date: Date
    let books: [SampleBook]
}

@MainActor @Observable
final class Archive {
    private let directory: URL
    private(set) var records: [Record] = []
    var selected: Record?
    var message: String?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Recaps")) {
        self.directory = directory
    }

    func load() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
            records = files.compactMap { url in
                guard let record = try? JSONDecoder().decode(Record.self, from: Data(contentsOf: url)),
                      url.lastPathComponent == filename(record) else { return nil }
                return record
            }.sorted { $0.date > $1.date }
            if records.count != files.count { message = "一部の記録を読み込めませんでした。" }
        } catch {
            message = "保存した記録を読み込めませんでした。"
        }
    }

    func save(_ books: [SampleBook]) {
        let record = Record(id: UUID(), date: Date(), books: books)
        selected = record
        do {
            let data = try JSONEncoder().encode(record)
            try data.write(to: directory.appending(path: filename(record)), options: [.atomic, .completeFileProtection])
            records.insert(record, at: 0)
            message = "この端末に保存しました。"
        } catch {
            message = "保存できませんでした。今だけ表示できます。"
        }
    }

    func delete(_ record: Record) {
        do {
            try FileManager.default.removeItem(at: directory.appending(path: filename(record)))
            records.removeAll { $0.id == record.id }
            if selected?.id == record.id { selected = nil }
            message = "記録を削除しました。"
        } catch {
            message = "削除できませんでした。"
        }
    }

    private func filename(_ record: Record) -> String { record.id.uuidString + ".json" }
}
