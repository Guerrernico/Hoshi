//
//  UpdatesHistoryManager.swift
//  Hoshi
//
//  Keeps a found UpdateResult visible for a few days after the check that
//  found it, instead of only for the one screen-open that ran it — same
//  plain-JSON-in-Documents pattern as Hoshi/Library/CustomSeasonManager.swift.
//  Not part of HoshiBackup: this is a short-lived, re-derivable log (the
//  next check regenerates whatever's still actually true), not real state
//  worth carrying across a restore.
//

import Foundation

@MainActor
final class UpdatesHistoryManager: ObservableObject {
    static let shared = UpdatesHistoryManager()

    private static let retentionDays: TimeInterval = 3

    @Published private(set) var entries: [UpdateResult] = []
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("UpdatesHistory.json")
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([UpdateResult].self, from: raw) {
            entries = decoded
            prune()
        }
    }

    /// Everything still within the retention window, newest first.
    var recent: [UpdateResult] {
        entries.sorted { $0.foundAt > $1.foundAt }
    }

    func add(_ results: [UpdateResult]) {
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
