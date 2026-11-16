//
//  GingaUpdatesHistoryManager.swift
//  Hoshi
//
//  Manga/comics mirror of Hoshi/Library/UpdatesHistoryManager.swift.
//

import Foundation

@MainActor
final class GingaUpdatesHistoryManager: ObservableObject {
    static let shared = GingaUpdatesHistoryManager()

    private static let retentionDays: TimeInterval = 3

    @Published private(set) var entries: [MangaUpdateResult] = []
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("GingaUpdatesHistory.json")
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([MangaUpdateResult].self, from: raw) {
            entries = decoded
            prune()
        }
    }

    var recent: [MangaUpdateResult] {
        entries.sorted { $0.foundAt > $1.foundAt }
    }

    func add(_ results: [MangaUpdateResult]) {
        guard !results.isEmpty else { return }
        entries.append(contentsOf: results)
        prune()
        save()
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-Self.retentionDays * 86400)
        entries.removeAll { $0.foundAt < cutoff }
    }

    private func save() {
        guard let encoded = try? JSONEncoder().encode(entries) else { return }
        try? encoded.write(to: fileURL, options: .atomic)
    }
}
