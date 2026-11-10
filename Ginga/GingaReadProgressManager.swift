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

/// A bookmark carries its own title/cover/kind snapshot (same idea as
/// GingaModuleChoice) rather than just an itemId — this is the only
/// "in progress" signal Ginga has at all (no continuous last-read-position
/// tracking the way the video side's ProgressManager has), so it has to be
/// self-contained enough on its own to render MangaDiscoverView's "Continua
/// a leggere" row without a fresh network lookup, and to route into the
/// right kind's section there.
struct GingaBookmark: Codable, Identifiable {
    var id: String { "\(itemId)_\(chapterNumber)" }
    let itemId: Int
    let kind: GingaModuleKind
    let title: String
    let coverURL: String?
    let chapterNumber: Double
    let page: Int
    let date: Date
}

private struct GingaReadProgressData: Codable {
    var readChapters: [Int: Set<Double>] = [:]
    var bookmarks: [String: GingaBookmark] = [:]
    // Optional so a file saved before this existed decodes fine (Codable
    // synthesis treats a missing key on an Optional property as nil,
    // unlike the non-Optional dictionaries above) rather than needing yet
    // another versioned migration struct.
    var lastReadDates: [Int: Date]? = nil
}

/// The on-disk shape before GingaBookmark gained its title/cover/kind
/// snapshot (bookmarks used to be a bare page-index Int) — decoding the
/// current format above fails on an old file since `bookmarks`'s value
/// type changed, and without this intermediate step that failure would
/// fall straight through to the pre-bookmark legacy format below, which
/// also fails to decode an object with a "bookmarks" key at all, wiping
/// every already-read chapter. Bookmarks themselves are one-shot/ephemeral
/// either way, so only `readChapters` (real, long-lived progress) is worth
/// carrying over from this shape.
private struct GingaReadProgressDataV1: Codable {
    var readChapters: [Int: Set<Double>] = [:]
    var bookmarks: [String: Int] = [:]
}

@MainActor
final class GingaReadProgressManager: ObservableObject {
    static let shared = GingaReadProgressManager()

    @Published private(set) var readChapters: [Int: Set<Double>] = [:]
    @Published private(set) var bookmarks: [String: GingaBookmark] = [:]
    /// Last time any chapter of this item was marked read — mirrors the
    /// role ProgressManager.lastWatchedDate plays for "Ultimo guardato" on
    /// the video side, just coarser (per title, not per chapter, since
    /// readChapters itself carries no per-chapter date either).
    @Published private(set) var lastReadDates: [Int: Date] = [:]

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("GingaReadProgress.json")
        fileURL = url
        guard let raw = try? Data(contentsOf: url) else { return }
        if let decoded = try? JSONDecoder().decode(GingaReadProgressData.self, from: raw) {
            readChapters = decoded.readChapters
            bookmarks = decoded.bookmarks
            lastReadDates = decoded.lastReadDates ?? [:]
        } else if let v1 = try? JSONDecoder().decode(GingaReadProgressDataV1.self, from: raw) {
            readChapters = v1.readChapters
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
        lastReadDates[itemId] = Date()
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
        lastReadDates[itemId] = Date()
        save()
    }

    /// Clears every chapter marked read for this title — the manga-side
    /// equivalent of "Resetta i Progressi" on the continue-reading button.
    func resetAll(itemId: Int) {
        guard readChapters[itemId] != nil else { return }
        readChapters[itemId] = nil
        lastReadDates[itemId] = nil
        save()
    }

    /// Mirrors ProgressManager.lastWatchedDate for "Ultimo guardato" sorting.
    func lastReadDate(itemId: Int) -> Date? {
        lastReadDates[itemId]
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
    /// single saved slot implies. `kind`/`title`/`coverURL` are just along
    /// for the ride here (MangaReaderView already has all three), snapshot
    /// straight into the bookmark so MangaDiscoverView's "Continua a
    /// leggere" row can render and route without a fresh lookup.
    func setBookmark(itemId: Int, kind: GingaModuleKind, title: String, coverURL: String?, chapterNumber: Double, page: Int) {
        bookmarks[bookmarkKey(itemId: itemId, chapterNumber: chapterNumber)] = GingaBookmark(
            itemId: itemId, kind: kind, title: title, coverURL: coverURL, chapterNumber: chapterNumber, page: page, date: Date()
        )
        save()
    }

    /// Every bookmark that hasn't been consumed yet, newest first — the
    /// only "in progress" signal this manager has, so it's what
    /// MangaDiscoverView's "Continua a leggere" row is built from. A title
    /// drops out of it the moment its bookmarked chapter is reopened (the
    /// bookmark is consumed then, see consumeBookmark below), same as
    /// everywhere else this one-shot bookmark is used.
    var activeBookmarks: [GingaBookmark] {
        bookmarks.values.sorted { $0.date > $1.date }
    }

    /// Reads AND removes the bookmarked page in one step — called once,
    /// right when a chapter's pages actually load, so it only ever resumes
    /// there the one time; a normal close afterward (not another Bookmark
    /// tap) has nothing left to consume on the next open.
    func consumeBookmark(itemId: Int, chapterNumber: Double) -> Int? {
        let key = bookmarkKey(itemId: itemId, chapterNumber: chapterNumber)
        guard let page = bookmarks[key]?.page else { return nil }
        bookmarks[key] = nil
        save()
        return page
    }

    private func save() {
        let snapshot = GingaReadProgressData(readChapters: readChapters, bookmarks: bookmarks, lastReadDates: lastReadDates)
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
