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
//  Also holds one-shot page bookmarks (see `bookmarks` below) — a
//  deliberately different, much narrower feature than real per-page
//  progress: set only by explicitly tapping the reader's own Bookmark
//  button (which also closes the chapter), and consumed — read once, then
//  deleted — the next time that exact chapter opens, so it resumes there
//  exactly once rather than remembering a position forever the way a
//  "last read page" feature would.
//
//  Same plain-JSON-file-in-Documents persistence style as
//  GingaLibraryManager/AidokuModuleManager, not ProgressManager's heavier
//  accessQueue-barrier design — that one exists to absorb a high-frequency
//  AVPlayer time observer, which has no equivalent here.
//

import Foundation

private struct GingaReadProgressData: Codable {
    var readChapters: [Int: Set<Double>] = [:]
    var bookmarks: [String: Int] = [:]
}

@MainActor
final class GingaReadProgressManager: ObservableObject {
    static let shared = GingaReadProgressManager()

    @Published private(set) var readChapters: [Int: Set<Double>] = [:]
    @Published private(set) var bookmarks: [String: Int] = [:]

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("GingaReadProgress.json")
        fileURL = url
        guard let raw = try? Data(contentsOf: url) else { return }
        if let decoded = try? JSONDecoder().decode(GingaReadProgressData.self, from: raw) {
            readChapters = decoded.readChapters
            bookmarks = decoded.bookmarks
        } else if let legacy = try? JSONDecoder().decode([Int: Set<Double>].self, from: raw) {
            // Pre-bookmark file format was just the bare dictionary —
            // migrated in place rather than losing existing read history
            // the first time this loads after the format changed.
            readChapters = legacy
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

    private func bookmarkKey(itemId: Int, chapterNumber: Double) -> String {
        "\(itemId)_\(chapterNumber)"
    }

    /// Sets the page (index into the reader's own `pages` array) to resume
    /// at next time this exact chapter opens — overwrites any existing
    /// bookmark for it, same "the last Bookmark tap wins" behavior a
    /// single saved slot implies.
    func setBookmark(itemId: Int, chapterNumber: Double, page: Int) {
        bookmarks[bookmarkKey(itemId: itemId, chapterNumber: chapterNumber)] = page
        save()
    }

    /// Reads AND removes the bookmarked page in one step — called once,
    /// right when a chapter's pages actually load, so it only ever resumes
    /// there the one time; a normal close afterward (not another Bookmark
    /// tap) has nothing left to consume on the next open.
    func consumeBookmark(itemId: Int, chapterNumber: Double) -> Int? {
        let key = bookmarkKey(itemId: itemId, chapterNumber: chapterNumber)
        guard let page = bookmarks[key] else { return nil }
        bookmarks[key] = nil
        save()
        return page
    }

    private func save() {
        let snapshot = GingaReadProgressData(readChapters: readChapters, bookmarks: bookmarks)
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
