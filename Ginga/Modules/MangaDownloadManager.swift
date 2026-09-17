//
//  MangaDownloadManager.swift
//  Hoshi
//
//  Downloads a chapter's pages for offline reading — the Ginga
//  counterpart to Hoshi/Downloads/DownloadManager.swift, but a much
//  lighter port: that one runs a real background URLSession (so a video
//  download survives app suspension) because a movie/episode file can
//  take a long time; a chapter is a handful of small images, so this
//  follows the same manager's own HLSDownloader instead — a plain
//  foreground Task per item, demoted back to `.queued` on relaunch if it
//  was still `.downloading` (see init below) rather than a second
//  background-session identifier, which felt like a lot of extra
//  plumbing for something this quick.
//
//  A queued/downloading item can't be resumed after the app is killed
//  using the module objects it started with (a JS module's script, an
//  Aidoku Manga/Chapter pair) — those aren't cheap to keep in memory
//  forever, so MangaDownloadOrigin instead stores just enough to
//  re-resolve them (a JS service's id, looked up fresh in
//  MangaServiceManager; an Aidoku source's key plus its own Codable
//  Manga/Chapter). A *completed* download never needs any of this again —
//  see MangaReaderView.loadPages(), which reads a finished chapter
//  straight off disk without even glancing at its origin.
//

import AidokuRunner
import Foundation

enum MangaDownloadStatus: String, Codable {
    case queued, downloading, completed, failed
}

/// Just enough to re-resolve a chapter's page list later — not the live
/// MangaService/AidokuRunner.Manga objects themselves, which either embed
/// a whole script (JS) or would go stale if kept as a snapshot instead of
/// looked up fresh (Aidoku's own Source, reloaded from disk each time via
/// AidokuModuleManager.loadedSource(for:) already).
enum MangaDownloadOrigin: Codable, Equatable {
    case js(serviceId: UUID, href: String)
    case aidoku(sourceKey: String, manga: AidokuRunner.Manga, chapter: AidokuRunner.Chapter)
}

extension MangaChapterSource {
    /// nil for a `.downloaded` origin — that one only ever shows up when
    /// re-opening an already-completed chapter (DownloadedChaptersView),
    /// never as something the download picker itself would offer, so
    /// there's nothing meaningful to enqueue.
    var downloadOrigin: MangaDownloadOrigin? {
        switch origin {
        case .js(let service, let href): return .js(serviceId: service.id, href: href)
        case .aidoku(let sourceKey, let manga, let chapter): return .aidoku(sourceKey: sourceKey, manga: manga, chapter: chapter)
        case .downloaded: return nil
        }
    }
}

struct MangaDownloadItem: Identifiable, Codable, Equatable {
    let id: String
    let itemId: Int
    let kind: GingaModuleKind
    let mangaTitle: String
    let coverURL: String?
    let chapterNumber: Double
    let sourceName: String
    let origin: MangaDownloadOrigin
    var status: MangaDownloadStatus
    var totalPages: Int
    var downloadedPages: Int
    var errorMessage: String?
    let dateAdded: Date
    var dateCompleted: Date?

    var progress: Double {
        guard totalPages > 0 else { return 0 }
        return Double(downloadedPages) / Double(totalPages)
    }
}

enum MangaDownloadError: LocalizedError {
    case noPages
    case pageFailed(Int)
    case moduleUnavailable

    var errorDescription: String? {
        switch self {
        case .noPages: return "Il modulo non ha restituito nessuna pagina."
        case .pageFailed(let index): return "Impossibile scaricare la pagina \(index + 1)."
        case .moduleUnavailable: return "Il modulo usato per questo capitolo non è più disponibile."
        }
    }
}

private struct MangaDownloadsData: Codable {
    var items: [MangaDownloadItem] = []
}

@MainActor
final class MangaDownloadManager: ObservableObject {
    static let shared = MangaDownloadManager()

    @Published private(set) var items: [MangaDownloadItem] = []

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private let maxConcurrentDownloads = 2

    private let downloadsDirectory: URL
    private let persistenceURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        downloadsDirectory = documents.appendingPathComponent("MangaDownloads", isDirectory: true)
        persistenceURL = documents.appendingPathComponent("MangaDownloadsData.json")
        try? FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)

        if let raw = try? Data(contentsOf: persistenceURL), let decoded = try? JSONDecoder().decode(MangaDownloadsData.self, from: raw) {
            items = decoded.items
        }

        // Nothing survives app relaunch to back a `.downloading` item (no
        // background session here — see the file header) — demoted back
        // to `.queued` so processQueue() below picks it up again.
        for index in items.indices where items[index].status == .downloading {
            items[index].status = .queued
        }
        save()
        processQueue()
    }

    static func id(itemId: Int, kind: GingaModuleKind, chapterNumber: Double) -> String {
        "dl_manga_\(kind.rawValue)_\(itemId)_\(chapterNumber)"
    }

    func item(itemId: Int, kind: GingaModuleKind, chapterNumber: Double) -> MangaDownloadItem? {
        items.first { $0.id == Self.id(itemId: itemId, kind: kind, chapterNumber: chapterNumber) }
    }

    func status(itemId: Int, kind: GingaModuleKind, chapterNumber: Double) -> MangaDownloadStatus? {
        item(itemId: itemId, kind: kind, chapterNumber: chapterNumber)?.status
    }

    /// The completed chapter's page files on disk, in order — nil if it
    /// isn't actually complete, or the files went missing (deleted from
    /// Settings, say) since being marked so.
    func localPageURLs(for item: MangaDownloadItem) -> [URL]? {
        guard item.status == .completed, item.totalPages > 0 else { return nil }
        let dir = chapterDirectory(id: item.id)
        let urls = (0..<item.totalPages).map { dir.appendingPathComponent("\($0)") }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        return urls
    }

    /// No-op if this exact chapter is already completed, downloading, or
    /// queued — picking it again in the download sheet just leaves it
    /// alone rather than restarting it.
    func enqueue(itemId: Int, kind: GingaModuleKind, mangaTitle: String, coverURL: String?, chapterNumber: Double, source: MangaChapterSource) {
        guard let downloadOrigin = source.downloadOrigin else { return }
        let id = Self.id(itemId: itemId, kind: kind, chapterNumber: chapterNumber)
        if let existing = items.first(where: { $0.id == id }), existing.status != .failed {
            return
        }

        let newItem = MangaDownloadItem(
            id: id, itemId: itemId, kind: kind, mangaTitle: mangaTitle, coverURL: coverURL,
            chapterNumber: chapterNumber, sourceName: source.sourceName, origin: downloadOrigin,
            status: .queued, totalPages: 0, downloadedPages: 0, errorMessage: nil, dateAdded: Date(), dateCompleted: nil
        )
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx] = newItem
        } else {
            items.append(newItem)
        }
        save()
        processQueue()
    }

    func retry(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }), items[idx].status == .failed else { return }
        items[idx].status = .queued
        items[idx].errorMessage = nil
        save()
        processQueue()
    }

    /// Cancels an in-flight download or deletes a finished one, files and
    /// all.
    func remove(id: String) {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        items.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: chapterDirectory(id: id))
        save()
        processQueue()
    }

    private func chapterDirectory(id: String) -> URL {
        downloadsDirectory.appendingPathComponent(id, isDirectory: true)
    }

    private func processQueue() {
        let runningCount = items.filter { $0.status == .downloading }.count
        guard runningCount < maxConcurrentDownloads else { return }
        let queued = items.filter { $0.status == .queued }
        for item in queued.prefix(maxConcurrentDownloads - runningCount) {
            start(item)
        }
    }

    private func start(_ item: MangaDownloadItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].status = .downloading
        items[idx].errorMessage = nil
        save()

        activeTasks[item.id] = Task { [weak self] in
            await self?.runDownload(id: item.id)
        }
    }

    private func runDownload(id: String) async {
        defer {
            activeTasks[id] = nil
            processQueue()
        }
        guard let item = items.first(where: { $0.id == id }) else { return }

        do {
            let pages = try await resolvePages(for: item.origin)
            guard !pages.isEmpty else { throw MangaDownloadError.noPages }

            if let idx = items.firstIndex(where: { $0.id == id }) {
                items[idx].totalPages = pages.count
                save()
            }

            let dir = chapterDirectory(id: id)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            for (index, page) in pages.enumerated() {
                try Task.checkCancellation()
                guard let request = await buildPageRequest(for: page) else {
                    throw MangaDownloadError.pageFailed(index)
                }
                let (data, _) = try await URLSession.shared.data(for: request)
                try data.write(to: dir.appendingPathComponent("\(index)"), options: .atomic)

                guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
                items[idx].downloadedPages = index + 1
                // Throttled like DownloadManager's own progress saves —
                // no need to hit disk on every single page.
                if index % 3 == 0 { save() }
            }

            guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
            items[idx].status = .completed
            items[idx].dateCompleted = Date()
            save()
        } catch is CancellationError {
            // remove(id:) already updated state/cleaned up files.
        } catch {
            guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
            items[idx].status = .failed
            items[idx].errorMessage = (error as? MangaDownloadError)?.errorDescription ?? error.localizedDescription
            save()
        }
    }

    private func resolvePages(for origin: MangaDownloadOrigin) async throws -> [MangaPageRef] {
        switch origin {
        case .js(let serviceId, let href):
            guard let service = MangaServiceManager.shared.services.first(where: { $0.id == serviceId }) else {
                throw MangaDownloadError.moduleUnavailable
            }
            let controller = MangaJSController()
            controller.loadScript(service.jsScript)
            let urls: [String] = await withCheckedContinuation { continuation in
                controller.fetchPages(chapterUrl: href) { continuation.resume(returning: $0) }
            }
            return urls.map { MangaPageRef(urlString: $0, headers: [:], aidokuSourceKey: nil) }
        case .aidoku(let sourceKey, let manga, let chapter):
            let source = try await AidokuModuleManager.shared.loadedSource(for: sourceKey)
            let pageList = try await source.getPageList(manga: manga, chapter: chapter)
            return pageList.compactMap { page -> MangaPageRef? in
                if case .url(let url, let context) = page.content {
                    return MangaPageRef(urlString: url.absoluteString, headers: context ?? [:], aidokuSourceKey: sourceKey)
                }
                return nil
            }
        }
    }

    private func save() {
        let snapshot = MangaDownloadsData(items: items)
        let url = persistenceURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
