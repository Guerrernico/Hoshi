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

    func resetChapter(itemId: Int, chapterNumber: Double) {
        guard isRead(itemId: itemId, chapterNumber: chapterNumber) else { return }
        readChapters[itemId]?.remove(chapterNumber)
        save()
    }

    /// Marks every number in `chapterNumbers` strictly before `number` as
    /// read — "previous", not including the chapter itself, same meaning
    /// as EpisodeRow's own "Segna tutti i Precedenti come Visti".
    func markAllPrevious(itemId: Int, chapterNumbers: [Double], before number: Double) {
        var set = readChapters[itemId] ?? []
        for n in chapterNumbers where n < number { set.insert(n) }
        readChapters[itemId] = set
        save()
    }

    /// Clears every chapter marked read for this title — the manga-side
    /// equivalent of "Resetta i Progressi" on the continue-reading button.
    func resetAll(itemId: Int) {
        guard readChapters[itemId] != nil else { return }
        readChapters[itemId] = nil
        save()
    }

    /// Wholesale-replaces the current read state — same semantics as
    /// LibraryManager/GingaLibraryManager's own restore(_:), used by
    /// BackupManager. `readChapters` is already directly readable (just
    /// `private(set)`), so there's no need for a separate snapshot()
    /// getter the way ProgressManager needs one for its own
    /// accessQueue-protected storage.
    func restore(_ data: [Int: Set<Double>]) {
        readChapters = data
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
