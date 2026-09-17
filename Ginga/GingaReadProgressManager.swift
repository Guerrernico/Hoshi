//
//  GingaReadProgressManager.swift
//  Hoshi
//
//  Tracks which chapters/issues have been read — deliberately coarse per
//  request: no page-by-page position is kept (leaving and reopening a
//  chapter doesn't resume mid-page), just whether the reader was ever
//  scrolled to that chapter's last page. Keyed by the same AniList/Comic
//  Vine `itemId` GingaLibraryItem already uses rather than by module/
//  source, since the same chapter can come from more than one active
//  module and only needs to be read once regardless of which source it
//  was read through.
//
//  Same plain-JSON-file-in-Documents persistence style as
//  GingaLibraryManager/AidokuModuleManager, not ProgressManager's heavier
//  accessQueue-barrier design — that one exists to absorb a high-frequency
//  AVPlayer time observer, which has no equivalent here.
//

import Foundation

@MainActor
final class GingaReadProgressManager: ObservableObject {
    static let shared = GingaReadProgressManager()

    @Published private(set) var readChapters: [Int: Set<Double>] = [:]

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("GingaReadProgress.json")
        fileURL = url
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([Int: Set<Double>].self, from: raw) {
            readChapters = decoded
        }
    }

    func isRead(itemId: Int, chapterNumber: Double) -> Bool {
        readChapters[itemId]?.contains(chapterNumber) ?? false
    }

    func markAsRead(itemId: Int, chapterNumber: Double) {
        guard !isRead(itemId: itemId, chapterNumber: chapterNumber) else { return }
        readChapters[itemId, default: []].insert(chapterNumber)
        save()
    }

    private func save() {
        let snapshot = readChapters
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
