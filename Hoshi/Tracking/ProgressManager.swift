//
//  ProgressManager.swift
//  Hoshi
//
//  Ported from LunaNew's ProgressManager — tracks how much of a movie or
//  episode has been watched (current playback position, total duration,
//  whether it counts as "watched" at 95%+), persisted as JSON in the
//  Documents directory and updated live from the player via a periodic
//  AVPlayer time observer.
//
//  Not ported: LunaNew's ProgressSyncManager (cross-device/Trakt cloud sync)
//  — that needs its own account/keychain/network infrastructure Hoshi
//  doesn't have and wasn't asked for. The bulk "mark all episodes/season
//  as watched" helpers also drop LunaNew's automatic TMDB show-title
//  lookup (its TMDBSeasonDetail carries a season name Hoshi's doesn't
//  decode) in favor of the caller just passing the title it already has.
//

import Foundation
import AVFoundation

// MARK: - Data Models

struct ProgressData: Codable {
    var movieProgress: [MovieProgressEntry] = []
    var episodeProgress: [EpisodeProgressEntry] = []

    mutating func updateMovie(_ entry: MovieProgressEntry) {
        if let index = movieProgress.firstIndex(where: { $0.id == entry.id }) {
            movieProgress[index] = entry
        } else {
            movieProgress.append(entry)
        }
    }

    mutating func updateEpisode(_ entry: EpisodeProgressEntry) {
        if let index = episodeProgress.firstIndex(where: { $0.id == entry.id }) {
            episodeProgress[index] = entry
        } else {
            episodeProgress.append(entry)
        }
    }

    func findMovie(id: Int) -> MovieProgressEntry? {
        movieProgress.first { $0.id == id }
    }

    func findEpisode(showId: Int, season: Int, episode: Int) -> EpisodeProgressEntry? {
        episodeProgress.first { $0.showId == showId && $0.seasonNumber == season && $0.episodeNumber == episode }
    }
}

struct MovieProgressEntry: Codable, Identifiable {
    let id: Int
    let title: String
    var currentTime: Double = 0
    var totalDuration: Double = 0
    var isWatched: Bool = false
    var lastUpdated: Date = Date()

    var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return min(currentTime / totalDuration, 1.0)
    }
}

struct EpisodeProgressEntry: Codable, Identifiable {
    let id: String
    let showId: Int
    var showTitle: String?
    let seasonNumber: Int
    let episodeNumber: Int
    var currentTime: Double = 0
    var totalDuration: Double = 0
    var isWatched: Bool = false
    var lastUpdated: Date = Date()

    var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return min(currentTime / totalDuration, 1.0)
    }

    init(showId: Int, seasonNumber: Int, episodeNumber: Int) {
        self.id = "ep_\(showId)_s\(seasonNumber)_e\(episodeNumber)"
        self.showId = showId
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
    }
}

// MARK: - ProgressManager

final class ProgressManager: @unchecked Sendable {
    static let shared = ProgressManager()

    private let fileManager = FileManager.default
    private var progressData: ProgressData = ProgressData()
    private let progressFileURL: URL
    private let debounceInterval: TimeInterval = 2.0
    private var debounceTask: Task<Void, Never>?
    private let accessQueue = DispatchQueue(label: "com.hoshi.progress-manager", attributes: .concurrent)

    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        self.progressFileURL = Self.documentsDirectory.appendingPathComponent("ProgressData.json")
        loadProgressData()
    }

    // MARK: - Data Persistence

    private func loadProgressData() {
        guard fileManager.fileExists(atPath: progressFileURL.path) else {
            Logger.shared.log("Progress file not found, initializing new data", type: "Progress")
            return
        }

        do {
            let data = try Data(contentsOf: progressFileURL)
            let decoded = try JSONDecoder().decode(ProgressData.self, from: data)
            accessQueue.async(flags: .barrier) { [weak self] in
                self?.progressData = decoded
            }
            Logger.shared.log("Progress data loaded successfully (\(decoded.movieProgress.count) movies, \(decoded.episodeProgress.count) episodes)", type: "Progress")
        } catch {
            Logger.shared.log("Failed to load progress data: \(error.localizedDescription)", type: "Error")
        }
    }

    private func saveProgressData() {
        accessQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let data = try JSONEncoder().encode(self.progressData)
                try data.write(to: self.progressFileURL, options: .atomic)
                Logger.shared.log("Progress data saved successfully", type: "Progress")
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .progressDataDidUpdate, object: nil)
                }
            } catch {
                Logger.shared.log("Failed to save progress data: \(error.localizedDescription)", type: "Error")
            }
        }
    }

    private func debouncedSave() {
        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(debounceInterval * 1_000_000_000))
            if !Task.isCancelled {
                self.saveProgressData()
            }
        }
    }

    /// A copy of everything currently tracked — used only by the backup
    /// feature (see Hoshi/Backup/BackupManager.swift) to bundle progress
    /// alongside the library and installed modules.
    func snapshot() -> ProgressData {
        var result = ProgressData()
        accessQueue.sync { result = self.progressData }
        return result
    }

    /// Wholesale-replaces all tracked progress — used only by the backup
    /// feature's restore path. Saves immediately rather than debounced,
    /// since this is a one-off user action, not a hot per-second playback tick.
    func restore(_ data: ProgressData) {
        accessQueue.async(flags: .barrier) { [weak self] in
            self?.progressData = data
        }
        saveProgressData()
    }

    // MARK: - Movie Progress

    func updateMovieProgress(movieId: Int, title: String, currentTime: Double, totalDuration: Double) {
        guard currentTime >= 0 && totalDuration > 0 && currentTime <= totalDuration else {
            Logger.shared.log("Invalid progress values for movie \(title): currentTime=\(currentTime), totalDuration=\(totalDuration)", type: "Warning")
            return
        }

        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            var entry = self.progressData.findMovie(id: movieId) ?? MovieProgressEntry(id: movieId, title: title)

            // Rewatching an already-completed movie starts a fresh AVPlayerItem at 0 —
            // without this, the very first tick after pressing play would silently
            // overwrite the stored 100% progress with wherever playback actually is,
            // reading as "reset" even though the user only meant to watch it again.
            // It stays "watched" until explicitly reset via resetMovieProgress.
            guard !entry.isWatched else { return }

            entry.currentTime = currentTime
            entry.totalDuration = totalDuration
            entry.lastUpdated = Date()

            if entry.progress >= 0.95 {
                entry.isWatched = true
            }

            self.progressData.updateMovie(entry)
        }
        debouncedSave()
    }

    func getMovieProgress(movieId: Int, title: String) -> Double {
        var result: Double = 0.0
        accessQueue.sync {
            result = self.progressData.findMovie(id: movieId)?.progress ?? 0.0
        }
        return result
    }

    func getMovieCurrentTime(movieId: Int, title: String) -> Double {
        var result: Double = 0.0
        accessQueue.sync {
            result = self.progressData.findMovie(id: movieId)?.currentTime ?? 0.0
        }
        return result
    }

    func isMovieWatched(movieId: Int, title: String) -> Bool {
        var result: Bool = false
        accessQueue.sync {
            if let entry = self.progressData.findMovie(id: movieId) {
                result = entry.isWatched || entry.progress >= 0.95
            }
        }
        return result
    }

    func markMovieAsWatched(movieId: Int, title: String) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            var entry = self.progressData.findMovie(id: movieId) ?? MovieProgressEntry(id: movieId, title: title)

            entry.isWatched = true
            entry.currentTime = entry.totalDuration > 0 ? entry.totalDuration : 1.0
            entry.totalDuration = max(entry.totalDuration, 1.0)
            entry.lastUpdated = Date()
            self.progressData.updateMovie(entry)
            Logger.shared.log("Marked movie as watched: \(title)", type: "Progress")
        }
        saveProgressData()
    }

    func resetMovieProgress(movieId: Int, title: String) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            if var entry = self.progressData.findMovie(id: movieId) {
                entry.currentTime = 0
                entry.isWatched = false
                entry.lastUpdated = Date()
                self.progressData.updateMovie(entry)
                Logger.shared.log("Reset movie progress: \(title)", type: "Progress")
            }
        }
        saveProgressData()
    }

    // MARK: - Episode Progress

    func updateEpisodeProgress(showId: Int, showTitle: String? = nil, seasonNumber: Int, episodeNumber: Int, currentTime: Double, totalDuration: Double) {
        guard currentTime >= 0 && totalDuration > 0 && currentTime <= totalDuration else {
            Logger.shared.log("Invalid progress values for episode S\(seasonNumber)E\(episodeNumber): currentTime=\(currentTime), totalDuration=\(totalDuration)", type: "Warning")
            return
        }

        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber)
                ?? EpisodeProgressEntry(showId: showId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)

            // Same reasoning as updateMovieProgress: rewatching an already-completed
            // episode starts at 0, and without this guard the first tick would
            // overwrite its stored 100% progress — it stays "watched" until reset.
            guard !entry.isWatched else { return }

            if let showTitle, !showTitle.isEmpty {
                entry.showTitle = showTitle
            }
            entry.currentTime = currentTime
            entry.totalDuration = totalDuration
            entry.lastUpdated = Date()

            if entry.progress >= 0.95 {
                entry.isWatched = true
            }

            self.progressData.updateEpisode(entry)
        }
        debouncedSave()
    }

    func getEpisodeProgress(showId: Int, seasonNumber: Int, episodeNumber: Int) -> Double {
        var result: Double = 0.0
        accessQueue.sync {
            result = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber)?.progress ?? 0.0
        }
        return result
    }

    func getEpisodeCurrentTime(showId: Int, seasonNumber: Int, episodeNumber: Int) -> Double {
        var result: Double = 0.0
        accessQueue.sync {
            result = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber)?.currentTime ?? 0.0
        }
        return result
    }

    func isEpisodeWatched(showId: Int, seasonNumber: Int, episodeNumber: Int) -> Bool {
        var result: Bool = false
        accessQueue.sync {
            if let entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber) {
                result = entry.isWatched || entry.progress >= 0.95
            }
        }
        return result
    }

    /// How many episodes of `showId` (across every season) are marked watched
    /// — powers the "X/Y episodi" line in a library folder's list view.
    func watchedEpisodeCount(showId: Int) -> Int {
        var result = 0
        accessQueue.sync {
            result = self.progressData.episodeProgress.filter {
                $0.showId == showId && ($0.isWatched || $0.progress >= 0.95)
            }.count
        }
        return result
    }

    /// Powers the "Ultimo guardato" library sort — nil when nothing's ever
    /// been played, so the caller can sort that to the back rather than
    /// treating it as some arbitrarily-ancient date. A movie has one entry
    /// of its own; a show's "last watched" is the most recent of any of its
    /// episodes', not just the latest one by number (rewatching an early
    /// episode should bump the show back up, same as it would for a movie).
    func lastWatchedDate(tmdbId: Int, isMovie: Bool) -> Date? {
        var result: Date?
        accessQueue.sync {
            if isMovie {
                result = self.progressData.findMovie(id: tmdbId)?.lastUpdated
            } else {
                result = self.progressData.episodeProgress
                    .filter { $0.showId == tmdbId }
                    .map(\.lastUpdated)
                    .max()
            }
        }
        return result
    }

    func markEpisodeAsWatched(showId: Int, seasonNumber: Int, episodeNumber: Int) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber)
                ?? EpisodeProgressEntry(showId: showId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)

            entry.isWatched = true
            if entry.totalDuration <= 0 {
                entry.totalDuration = 1.0
            }
            entry.currentTime = entry.totalDuration
            entry.lastUpdated = Date()
            self.progressData.updateEpisode(entry)
            Logger.shared.log("Marked episode as watched: S\(seasonNumber)E\(episodeNumber)", type: "Progress")
        }
        saveProgressData()
    }

    func resetEpisodeProgress(showId: Int, seasonNumber: Int, episodeNumber: Int) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            if var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber) {
                entry.currentTime = 0
                entry.isWatched = false
                entry.lastUpdated = Date()
                self.progressData.updateEpisode(entry)
                Logger.shared.log("Reset episode progress: S\(seasonNumber)E\(episodeNumber)", type: "Progress")
            }
        }
        saveProgressData()
    }

    /// Marks every episode before `episodeNumber` in `seasonNumber` as
    /// watched, and every episode of every earlier season too — full parity
    /// with LunaNew's own version, not just the same-season subset. `async`
    /// because marking earlier seasons needs a TMDB fetch per season.
    func markPreviousEpisodesAsWatched(showId: Int, showTitle: String? = nil, seasonNumber: Int, episodeNumber: Int) async {
        if episodeNumber > 1 {
            accessQueue.async(flags: .barrier) { [weak self] in
                guard let self = self else { return }
                for e in 1..<episodeNumber {
                    var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: e)
                        ?? EpisodeProgressEntry(showId: showId, seasonNumber: seasonNumber, episodeNumber: e)

                    entry.isWatched = true
                    if entry.totalDuration <= 0 {
                        entry.totalDuration = 1.0
                    }
                    entry.currentTime = entry.totalDuration
                    if let showTitle, !showTitle.isEmpty {
                        entry.showTitle = showTitle
                    }
                    entry.lastUpdated = Date()

                    self.progressData.updateEpisode(entry)
                }

                Logger.shared.log("Marked previous episodes as watched for S\(seasonNumber) up to E\(episodeNumber - 1)", type: "Progress")
            }
            saveProgressData()
        }

        guard seasonNumber > 1 else { return }

        for s in stride(from: seasonNumber - 1, through: 1, by: -1) {
            guard let detail = try? await TMDBService.shared.seasonDetail(tvShowId: showId, seasonNumber: s) else {
                Logger.shared.log("Failed to load season \(s) details for show \(showId)", type: "Progress")
                continue
            }

            accessQueue.async(flags: .barrier) { [weak self] in
                guard let self = self else { return }
                for ep in detail.episodes {
                    var entry = self.progressData.findEpisode(showId: showId, season: s, episode: ep.episodeNumber)
                        ?? EpisodeProgressEntry(showId: showId, seasonNumber: s, episodeNumber: ep.episodeNumber)

                    entry.isWatched = true
                    if entry.totalDuration <= 0 {
                        entry.totalDuration = 1.0
                    }
                    entry.currentTime = entry.totalDuration
                    if let showTitle, !showTitle.isEmpty {
                        entry.showTitle = showTitle
                    }
                    entry.lastUpdated = Date()

                    self.progressData.updateEpisode(entry)
                }

                Logger.shared.log("Marked previous season \(s) episodes as watched for show \(showId)", type: "Progress")
            }
            saveProgressData()
        }
    }

    func markSeasonAsWatched(showId: Int, showTitle: String? = nil, seasonNumber: Int, episodes: [TMDBEpisode]) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }

            for episode in episodes {
                var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episode.episodeNumber)
                    ?? EpisodeProgressEntry(showId: showId, seasonNumber: seasonNumber, episodeNumber: episode.episodeNumber)

                entry.isWatched = true
                if entry.totalDuration <= 0 {
                    entry.totalDuration = 1.0
                }
                entry.currentTime = entry.totalDuration
                if let showTitle, !showTitle.isEmpty {
                    entry.showTitle = showTitle
                }
                entry.lastUpdated = Date()

                self.progressData.updateEpisode(entry)
            }

            Logger.shared.log("Marked season \(seasonNumber) as watched for show \(showId) with \(episodes.count) episodes", type: "Progress")
        }
        saveProgressData()
    }

    func resetSeasonProgress(showId: Int, seasonNumber: Int, episodes: [TMDBEpisode]) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }

            for episode in episodes {
                if var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episode.episodeNumber) {
                    entry.currentTime = 0
                    entry.isWatched = false
                    entry.lastUpdated = Date()
                    self.progressData.updateEpisode(entry)
                }
            }

            Logger.shared.log("Reset season \(seasonNumber) progress for show \(showId) with \(episodes.count) episodes", type: "Progress")
        }
        saveProgressData()
    }

    /// Fetches every season's episode list from TMDB and marks all of it as
    /// watched — the one bulk operation that needs a network round trip
    /// rather than just touching locally-known data.
    func markAllSeriesEpisodesAsWatched(showId: Int, tvShowDetail: TMDBTVShowWithSeasons?) {
        guard let tvShowDetail = tvShowDetail else { return }

        Task {
            for season in tvShowDetail.seasons.filter({ $0.seasonNumber > 0 }).sorted(by: { $0.seasonNumber < $1.seasonNumber }) {
                do {
                    let detail = try await TMDBService.shared.seasonDetail(tvShowId: showId, seasonNumber: season.seasonNumber)

                    accessQueue.async(flags: .barrier) { [weak self] in
                        guard let self = self else { return }

                        for episode in detail.episodes {
                            var entry = self.progressData.findEpisode(showId: showId, season: season.seasonNumber, episode: episode.episodeNumber)
                                ?? EpisodeProgressEntry(showId: showId, seasonNumber: season.seasonNumber, episodeNumber: episode.episodeNumber)

                            entry.isWatched = true
                            if entry.totalDuration <= 0 {
                                entry.totalDuration = 1.0
                            }
                            entry.currentTime = entry.totalDuration
                            entry.showTitle = entry.showTitle ?? tvShowDetail.name
                            entry.lastUpdated = Date()

                            self.progressData.updateEpisode(entry)
                        }
                    }
                    self.saveProgressData()
                } catch {
                    Logger.shared.log("Failed to load season \(season.seasonNumber) for mark as watched: \(error.localizedDescription)", type: "Progress")
                    continue
                }
            }
            Logger.shared.log("Marked all episodes as watched for show \(showId)", type: "Progress")
        }
    }

    // MARK: - AVPlayer Extension

    /// Called once when playback actually starts for `mediaInfo` — if it was
    /// already marked watched, this resets it (currentTime back to 0,
    /// isWatched back to false) so this viewing is tracked as its own fresh
    /// pass: leaving partway through should land wherever was actually
    /// reached, not silently stay pinned at the old 100%. The `isWatched`
    /// guard inside updateMovieProgress/updateEpisodeProgress still exists
    /// for the same reason it always has (don't let a stray periodic tick
    /// after `markAsWatched` was set explicitly clobber that), it just no
    /// longer has anything to guard against here since this already reset
    /// the flag before the first tick of the new session ever fires.
    func beginPlaybackSession(for mediaInfo: MediaInfo) {
        accessQueue.async(flags: .barrier) { [weak self] in
            guard let self else { return }
            switch mediaInfo {
            case .movie(let id, _):
                guard var entry = self.progressData.findMovie(id: id), entry.isWatched else { return }
                entry.currentTime = 0
                entry.isWatched = false
                entry.lastUpdated = Date()
                self.progressData.updateMovie(entry)
            case .episode(let showId, _, let seasonNumber, let episodeNumber):
                guard var entry = self.progressData.findEpisode(showId: showId, season: seasonNumber, episode: episodeNumber),
                      entry.isWatched else { return }
                entry.currentTime = 0
                entry.isWatched = false
                entry.lastUpdated = Date()
                self.progressData.updateEpisode(entry)
            }
        }
        saveProgressData()
    }

    func addPeriodicTimeObserver(to player: AVPlayer, for mediaInfo: MediaInfo) -> Any? {
        let interval = CMTime(seconds: 1.0, preferredTimescale: CMTimeScale(NSEC_PER_SEC))

        return player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self,
                  let currentItem = player.currentItem,
                  currentItem.duration.seconds.isFinite,
                  currentItem.duration.seconds > 0 else {
                return
            }

            let currentTime = time.seconds
            let duration = currentItem.duration.seconds

            guard currentTime >= 0 && currentTime <= duration else { return }

            switch mediaInfo {
            case .movie(let id, let title):
                self.updateMovieProgress(movieId: id, title: title, currentTime: currentTime, totalDuration: duration)

            case .episode(let showId, let showTitle, let seasonNumber, let episodeNumber):
                self.updateEpisodeProgress(showId: showId, showTitle: showTitle, seasonNumber: seasonNumber, episodeNumber: episodeNumber, currentTime: currentTime, totalDuration: duration)
            }
        }
    }
}

// MARK: - MediaInfo Enum

enum MediaInfo {
    case movie(id: Int, title: String)
    case episode(showId: Int, showTitle: String?, seasonNumber: Int, episodeNumber: Int)
}

extension Notification.Name {
    static let progressDataDidUpdate = Notification.Name("progressDataDidUpdate")

    /// Posted by HoshiVideoPlayerView when it's dismissed, so a detail screen
    /// showing a progress bar can refresh right away instead of waiting for
    /// its next full appearance. LunaNew only posts the equivalent from its
    /// mpv player, not the AVPlayer one Hoshi is based on — added here since
    /// Hoshi has no other player to post it.
    static let playerDidClose = Notification.Name("playerDidClose")
}

// MARK: - Continue Watching Item

struct ContinueWatchingItem: Identifiable {
    let id: String
    let tmdbId: Int
    let title: String
    let isMovie: Bool
    let progress: Double
    let currentTime: Double
    let totalDuration: Double
    let lastUpdated: Date
    let seasonNumber: Int?
    let episodeNumber: Int?

    var formattedProgress: String {
        "\(Int(progress * 100))%"
    }

    var remainingTime: String {
        let remaining = max(0, totalDuration - currentTime)
        let minutes = Int(remaining) / 60
        if minutes < 60 {
            return "\(minutes)m rimanenti"
        } else {
            let hours = minutes / 60
            let mins = minutes % 60
            return "\(hours)h \(mins)m rimanenti"
        }
    }
}

extension ProgressManager {
    /// Powers Discover's "Continua a Guardare" row (see
    /// ContinueWatchingRow.swift) — a query over data this system already
    /// tracks, no separate storage needed.
    func getContinueWatchingItems(limit: Int = 10) -> [ContinueWatchingItem] {
        var items: [ContinueWatchingItem] = []

        accessQueue.sync {
            let movieItems = self.progressData.movieProgress
                .filter { !$0.isWatched && $0.progress > 0.02 && $0.progress < 0.95 }
                .map { movie in
                    ContinueWatchingItem(
                        id: "movie_\(movie.id)",
                        tmdbId: movie.id,
                        title: movie.title,
                        isMovie: true,
                        progress: movie.progress,
                        currentTime: movie.currentTime,
                        totalDuration: movie.totalDuration,
                        lastUpdated: movie.lastUpdated,
                        seasonNumber: nil,
                        episodeNumber: nil
                    )
                }

            let episodeItems = self.progressData.episodeProgress
                .filter { !$0.isWatched && $0.progress > 0.02 && $0.progress < 0.95 }
                .map { episode in
                    ContinueWatchingItem(
                        id: episode.id,
                        tmdbId: episode.showId,
                        title: episode.showTitle ?? "S\(episode.seasonNumber)E\(episode.episodeNumber)",
                        isMovie: false,
                        progress: episode.progress,
                        currentTime: episode.currentTime,
                        totalDuration: episode.totalDuration,
                        lastUpdated: episode.lastUpdated,
                        seasonNumber: episode.seasonNumber,
                        episodeNumber: episode.episodeNumber
                    )
                }

            items = (movieItems + episodeItems)
                .sorted { $0.lastUpdated > $1.lastUpdated }
        }

        return Array(items.prefix(limit))
    }
}
