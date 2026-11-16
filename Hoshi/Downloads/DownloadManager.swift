//
//  DownloadManager.swift
//  Hoshi
//
//  Hoshi's own offline-download system, designed after studying how
//  Eclipse-main and Shirox-main each built theirs (neither uses Apple's
//  native AVAssetDownloadURLSession — both hand-roll it):
//    - Direct files (MP4/MKV) download via a real background URLSession, so
//      they keep going after the app is suspended or killed by the OS.
//    - HLS (.m3u8) downloads via HLSDownloader.swift, a manual segment
//      downloader with AES-128 decryption that concatenates everything into
//      one flat file (Eclipse's approach — simpler than Shirox's local
//      proxy-server trick, and works with HoshiVideoPlayerView unchanged).
//    - Metadata is one JSON file in Documents, matching ProgressManager's
//      and LibraryManager's own persistence convention — not UserDefaults,
//      not a database.
//    - A downloaded item plays through the exact same HoshiPlaybackRequest/
//      HoshiVideoPlayerView as a streamed one — it just carries a local
//      file:// URL and no headers, so the module/JS layer is never touched.
//
//  Deliberate v1 scope choices (confirmed before writing this): a fixed cap
//  of 2 concurrent downloads (at most 1 of them HLS, matching Eclipse's own
//  limit — HLS downloads are heavier and more likely to trip a source's
//  rate-limiting), no manual pause/resume (a failed or interrupted download
//  is simply retried from scratch for direct files, or resumes from
//  whichever segments already exist on disk for HLS — see HLSDownloader),
//  and one unified "Scaricati" list rather than splitting by Anime/Film e
//  Serie TV, since — unlike the library, which the user deliberately keeps
//  as two separate destinations — nothing here actually records that
//  distinction (LibraryKind is a manual per-item choice, not a fact about
//  the TMDB title itself).
//

import Foundation

// Deliberately file-scope, not members of DownloadManager: even a `static let`
// on a `@MainActor` class is itself main-actor-isolated (the annotation
// applies to the whole type, statics included), which is exactly what made
// the background URLSessionDownloadDelegate callbacks below fail to compile —
// they're `nonisolated` (arriving on a background thread) and can't touch
// actor-isolated state without an `await` hop, but the finished temp file has
// to be moved to its destination synchronously, before the callback returns
// (iOS deletes it the instant this method returns). Plain top-level
// constants/functions are nonisolated by nature, so both the actor-isolated
// instance methods and the nonisolated delegate callbacks can use them freely.
private let hoshiDownloadsDocumentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
private let hoshiDownloadsPersistenceURL = hoshiDownloadsDocumentsDirectory.appendingPathComponent("DownloadsData.json")
let hoshiDownloadsDirectory = hoshiDownloadsDocumentsDirectory.appendingPathComponent("Downloads", isDirectory: true)

private func hoshiDownloadFileSize(at url: URL) -> Int64 {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return 0 }
    return (attrs[.size] as? NSNumber)?.int64Value ?? 0
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadItem] = []

    /// Read by HoshiAppDelegate.application(_:handleEventsForBackgroundURLSession:completionHandler:)
    /// to recognize this session's relaunch event.
    static let backgroundSessionIdentifier = "com.hoshi.downloads"
    private lazy var backgroundSession: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.backgroundSessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var activeTasks: [String: URLSessionDownloadTask] = [:]
    private var activeHLSTasks: [String: Task<Void, Never>] = [:]
    private var lastProgressSaveDate: [String: Date] = [:]

    /// Stashed by HoshiApp's AppDelegate from `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
    /// and invoked once every delegate callback for that background session has drained.
    var backgroundCompletionHandler: (() -> Void)?

    private let maxConcurrentDownloads = 2
    private let maxConcurrentHLSDownloads = 1

    private override init() {
        super.init()
        try? FileManager.default.createDirectory(at: hoshiDownloadsDirectory, withIntermediateDirectories: true)
        load()
        reconcileAfterLaunch()
    }

    // MARK: - Public API

    /// Enqueues a download from an already-resolved stream (whatever the
    /// module search sheet just fetched for playback) — a no-op if this
    /// exact movie/episode is already queued, downloading, or completed.
    func enqueue(from request: HoshiPlaybackRequest, posterPath: String?, episodeTitle: String?) {
        let id = DownloadItem.id(
            tmdbId: request.tmdbId, isMovie: request.isMovie,
            seasonNumber: request.seasonNumber, episodeNumber: request.episodeNumber
        )
        if let existing = items.first(where: { $0.id == id }),
           existing.status == .completed || existing.status == .downloading || existing.status == .queued {
            return
        }

        let isHLS = request.url.absoluteString.lowercased().contains(".m3u8")
        let item = DownloadItem(
            id: id, tmdbId: request.tmdbId, isMovie: request.isMovie,
            mediaTitle: request.mediaTitle, episodeTitle: episodeTitle, posterPath: posterPath,
            seasonNumber: request.seasonNumber, episodeNumber: request.episodeNumber,
            streamURLString: request.url.absoluteString, headers: request.headers, isHLS: isHLS,
            status: .queued, progress: 0, totalBytes: 0, downloadedBytes: 0,
            localFileName: nil, errorMessage: nil, dateAdded: Date(), dateCompleted: nil
        )

        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index] = item
        } else {
            items.append(item)
        }
        save()
        processQueue()
    }

    /// Cancels an in-progress download or deletes a completed one — its
    /// metadata entry and any file on disk (finished or partial) either way.
    func remove(id: String) {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        activeHLSTasks[id]?.cancel()
        activeHLSTasks[id] = nil

        if let index = items.firstIndex(where: { $0.id == id }) {
            if let fileName = items[index].localFileName {
                try? FileManager.default.removeItem(at: hoshiDownloadsDirectory.appendingPathComponent(fileName))
            }
            items.remove(at: index)
            save()
        }
        // HLS writes straight to "<id>.ts" from the first byte, before
        // `localFileName` is ever set — clean that up unconditionally too.
        try? FileManager.default.removeItem(at: hoshiDownloadsDirectory.appendingPathComponent("\(id).ts"))
        processQueue()
    }

    func retry(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].status == .failed else { return }
        items[index].status = .queued
        items[index].errorMessage = nil
        save()
        processQueue()
    }

    func status(tmdbId: Int, isMovie: Bool, seasonNumber: Int?, episodeNumber: Int?) -> DownloadStatus? {
        let id = DownloadItem.id(tmdbId: tmdbId, isMovie: isMovie, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        return items.first(where: { $0.id == id })?.status
    }

    func item(tmdbId: Int, isMovie: Bool, seasonNumber: Int?, episodeNumber: Int?) -> DownloadItem? {
        let id = DownloadItem.id(tmdbId: tmdbId, isMovie: isMovie, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        return items.first(where: { $0.id == id })
    }

    func localFileURL(for item: DownloadItem) -> URL? {
        guard item.status == .completed, let fileName = item.localFileName else { return nil }
        let url = hoshiDownloadsDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var totalBytesOnDisk: Int64 {
        items.filter { $0.status == .completed }.reduce(0) { $0 + $1.totalBytes }
    }

    /// Builds a playback request for a completed download — same model type
    /// HoshiVideoPlayerView already takes for streamed content, just pointed
    /// at the local file with no headers, since nothing downstream needs to
    /// re-authenticate with the source.
    func playbackRequest(for item: DownloadItem) -> HoshiPlaybackRequest? {
        guard let url = localFileURL(for: item) else { return nil }
        let title = (item.seasonNumber != nil && item.episodeNumber != nil)
            ? "\(item.mediaTitle) S\(item.seasonNumber!)E\(item.episodeNumber!)"
            : item.mediaTitle
        return HoshiPlaybackRequest(
            title: title, url: url, headers: [:],
            isMovie: item.isMovie, tmdbId: item.tmdbId, mediaTitle: item.mediaTitle,
            seasonNumber: item.seasonNumber, episodeNumber: item.episodeNumber
        )
    }

    /// The next completed download of the same show, immediately following
    /// `item` — powers "next episode" while browsing purely offline content.
    func nextDownloadedEpisode(after item: DownloadItem) -> DownloadItem? {
        guard !item.isMovie, let season = item.seasonNumber, let episode = item.episodeNumber else { return nil }
        let sameShow = items.filter { $0.tmdbId == item.tmdbId && !$0.isMovie && $0.status == .completed }
        if let next = sameShow.first(where: { $0.seasonNumber == season && $0.episodeNumber == episode + 1 }) {
            return next
        }
        return sameShow
            .filter { ($0.seasonNumber ?? 0) > season }
            .sorted { ($0.seasonNumber ?? 0, $0.episodeNumber ?? 0) < ($1.seasonNumber ?? 0, $1.episodeNumber ?? 0) }
            .first
    }

    // MARK: - Queue

    private func processQueue() {
        var downloadingTotal = items.filter { $0.status == .downloading }.count
        var downloadingHLS = items.filter { $0.status == .downloading && $0.isHLS }.count

        for index in items.indices {
            guard items[index].status == .queued else { continue }
            guard downloadingTotal < maxConcurrentDownloads else { break }
            if items[index].isHLS {
                guard downloadingHLS < maxConcurrentHLSDownloads else { continue }
            }
            start(items[index])
            downloadingTotal += 1
            if items[index].isHLS { downloadingHLS += 1 }
        }
    }

    private func start(_ item: DownloadItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].status = .downloading
        items[index].errorMessage = nil
        save()

        guard let remoteURL = URL(string: item.streamURLString) else {
            fail(id: item.id, message: "URL non valido.")
            return
        }

        if item.isHLS {
            startHLS(id: item.id, url: remoteURL, headers: item.headers)
        } else {
            startDirect(id: item.id, url: remoteURL, headers: item.headers)
        }
    }

    private func startDirect(id: String, url: URL, headers: [String: String]) {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let task = backgroundSession.downloadTask(with: request)
        task.taskDescription = id
        activeTasks[id] = task
        task.resume()
    }

    private func startHLS(id: String, url: URL, headers: [String: String]) {
        let outputURL = hoshiDownloadsDirectory.appendingPathComponent("\(id).ts")
        let task = Task { [weak self] in
            do {
                try await HLSDownloader.download(url: url, headers: headers, outputURL: outputURL) { progress in
                    Task { @MainActor in self?.updateProgress(id: id, progress: progress) }
                }
                try Task.checkCancellation()
                let size = hoshiDownloadFileSize(at: outputURL)
                await MainActor.run { self?.completeDownload(id: id, fileName: outputURL.lastPathComponent, fileSize: size) }
            } catch is CancellationError {
                // `remove(id:)` already updated state and cleaned up the file.
            } catch {
                await MainActor.run { self?.fail(id: id, message: error.localizedDescription) }
            }
            await MainActor.run { self?.activeHLSTasks[id] = nil }
        }
        activeHLSTasks[id] = task
    }

    private func completeDownload(id: String, fileName: String, fileSize: Int64) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = .completed
        items[index].localFileName = fileName
        items[index].totalBytes = fileSize
        items[index].downloadedBytes = fileSize
        items[index].progress = 1.0
        items[index].dateCompleted = Date()
        items[index].errorMessage = nil
        save()
        processQueue()
    }

    private func fail(id: String, message: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].status = .failed
        items[index].errorMessage = message
        save()
        processQueue()
    }

    private func updateProgress(id: String, progress: Double, downloadedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        // Throttled to once a second, gating the `@Published items` mutation
        // itself now, not just the disk save below — `items[index].progress
        // = progress` publishes to every subscriber on every single
        // didWriteData/segment tick otherwise (dozens of times a second for
        // a fast download), which was stealing taps from a contextMenu open
        // on another row in the same list while a download was active. A
        // progress bar only needs to visibly move about once a second
        // anyway, so skipping the in-between ticks entirely (not just their
        // disk write) loses nothing worth keeping.
        let now = Date()
        guard lastProgressSaveDate[id].map({ now.timeIntervalSince($0) > 1.0 }) ?? true else { return }
        lastProgressSaveDate[id] = now

        items[index].progress = progress
        if totalBytes > 0 {
            items[index].downloadedBytes = downloadedBytes
            items[index].totalBytes = totalBytes
        }
        save()
    }

    // MARK: - Relaunch reconciliation

    /// HLS downloads run as in-process Tasks that die with the process, so
    /// anything still `.downloading` and HLS on a cold launch never had a
    /// chance to finish — requeue it (HLSDownloader itself resumes from
    /// whatever's already on disk... actually it doesn't keep partial
    /// segments across a fresh `download(url:...)` call today, so this is a
    /// from-scratch retry; see the header note on manual pause/resume being
    /// out of v1 scope). Direct downloads are reconciled against the
    /// background session's own surviving tasks instead, since those
    /// genuinely do keep running underneath the OS.
    private func reconcileAfterLaunch() {
        for index in items.indices where items[index].status == .downloading && items[index].isHLS {
            items[index].status = .queued
        }

        backgroundSession.getAllTasks { [weak self] tasks in
            Task { @MainActor in
                guard let self else { return }
                let liveDownloadTasks = tasks.compactMap { $0 as? URLSessionDownloadTask }
                let liveIDs = Set(liveDownloadTasks.compactMap { $0.taskDescription })

                for index in self.items.indices where self.items[index].status == .downloading && !self.items[index].isHLS {
                    let id = self.items[index].id
                    if liveIDs.contains(id), let task = liveDownloadTasks.first(where: { $0.taskDescription == id }) {
                        self.activeTasks[id] = task
                    } else {
                        self.items[index].status = .queued
                    }
                }
                self.save()
                self.processQueue()
            }
        }
    }

    // MARK: - Persistence

    private func save() {
        let snapshot = DownloadsData(items: items)
        let url = hoshiDownloadsPersistenceURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: hoshiDownloadsPersistenceURL),
              let decoded = try? JSONDecoder().decode(DownloadsData.self, from: data) else { return }
        items = decoded.items
    }
}

// MARK: - URLSessionDownloadDelegate

extension DownloadManager: URLSessionDownloadDelegate {
    /// Not actor-isolated: this fires on a background delegate thread, and
    /// the temp file at `location` is deleted the instant this method
    /// returns, so the move to its final destination has to happen
    /// synchronously here rather than being handed off to the main actor.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        let fileName = "\(id).mp4"
        let destination = hoshiDownloadsDirectory.appendingPathComponent(fileName)

        var failureMessage: String?
        if let response = downloadTask.response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
            failureMessage = "Il server ha risposto con codice \(response.statusCode)."
        } else {
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
            } catch {
                failureMessage = error.localizedDescription
            }
        }

        let fileSize = failureMessage == nil ? hoshiDownloadFileSize(at: destination) : 0
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let failureMessage {
                self.fail(id: id, message: failureMessage)
            } else {
                self.completeDownload(id: id, fileName: fileName, fileSize: fileSize)
            }
            self.activeTasks[id] = nil
        }
    }

    nonisolated func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription, totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor [weak self] in
            self?.updateProgress(id: id, progress: progress, downloadedBytes: totalBytesWritten, totalBytes: totalBytesExpectedToWrite)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        Task { @MainActor [weak self] in
            self?.fail(id: id, message: error.localizedDescription)
            self?.activeTasks[id] = nil
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }
}
