//
//  CustomSeasonManager.swift
//  Hoshi
//
//  TMDB sometimes bundles an anime's real broadcast cours into one long
//  "season" (e.g. The Apothecary Diaries: 60 episodes under a single
//  Stagione 1, where AniList/MAL show 3 separate seasons) — a data
//  modeling choice on TMDB's own side, not something Hoshi's TMDB client
//  controls. This lets the user manually re-split one specific TMDB
//  season into several "seasons" purely for display, entirely on-device:
//  just a list of "a new season starts at episode N, called X" splits,
//  persisted the same plain-JSON-in-Documents way as
//  GingaReadProgressManager.
//
//  Deliberately contiguous-range based (not an arbitrary per-episode
//  grouping) — every real anime cour split is a contiguous run of episode
//  numbers, so a handful of start-episode boundaries fully describes any
//  split with no risk of gaps or overlaps, instead of a much fussier
//  per-episode multi-select.
//

import Foundation

struct CustomSeasonSplit: Codable, Identifiable, Hashable {
    let id: UUID
    var startEpisode: Int
    var title: String

    init(id: UUID = UUID(), startEpisode: Int, title: String) {
        self.id = id
        self.startEpisode = startEpisode
        self.title = title
    }
}

/// One season "tile" the detail screen's season selector actually shows —
/// either a whole, untouched TMDB season, or one slice of it once the user
/// has split it. `realSeasonNumber` is what TMDBService.seasonDetail(...)
/// still gets fetched with; `episodeRange` is applied client-side to filter
/// that fetched episode list down to just this tile's own slice.
struct DisplaySeason: Identifiable, Hashable {
    let id: String
    let title: String
    let posterPath: String?
    let realSeasonNumber: Int
    let episodeRange: ClosedRange<Int>

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }

    /// Expands one real TMDB season into its display tiles per `splits` —
    /// just itself, unchanged, when there are none.
    static func tiles(for season: TMDBSeason, splits: [CustomSeasonSplit]) -> [DisplaySeason] {
        let validSplits = splits.filter { $0.startEpisode > 1 }.sorted { $0.startEpisode < $1.startEpisode }

        guard !validSplits.isEmpty else {
            let upper = max(season.episodeCount ?? 1, 1)
            return [DisplaySeason(
                id: "s\(season.seasonNumber)",
                title: season.name,
                posterPath: season.posterPath,
                realSeasonNumber: season.seasonNumber,
                episodeRange: 1...upper
            )]
        }

        var tiles: [DisplaySeason] = []
        var currentStart = 1
        var currentTitle = season.name

        for split in validSplits {
            let upper = max(split.startEpisode - 1, currentStart)
            tiles.append(DisplaySeason(
                id: "s\(season.seasonNumber)_\(currentStart)",
                title: currentTitle,
                posterPath: season.posterPath,
                realSeasonNumber: season.seasonNumber,
                episodeRange: currentStart...upper
            ))
            currentStart = split.startEpisode
            currentTitle = split.title
        }

        let finalUpper = max(season.episodeCount ?? currentStart, currentStart)
        tiles.append(DisplaySeason(
            id: "s\(season.seasonNumber)_\(currentStart)",
            title: currentTitle,
            posterPath: season.posterPath,
            realSeasonNumber: season.seasonNumber,
            episodeRange: currentStart...finalUpper
        ))

        return tiles
    }
}

@MainActor
final class CustomSeasonManager: ObservableObject {
    static let shared = CustomSeasonManager()

    /// Keyed the same way `splits(showId:seasonNumber:)` looks it up — kept
    /// directly readable/replaceable (rather than wrapped in a private
    /// struct) so BackupManager can snapshot and restore it the same plain
    /// way it already does for GingaReadProgressManager's own readChapters.
    @Published private(set) var allSplits: [String: [CustomSeasonSplit]] = [:]
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("CustomSeasonSplits.json")
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([String: [CustomSeasonSplit]].self, from: raw) {
            allSplits = decoded
        }
    }

    private static func key(showId: Int, seasonNumber: Int) -> String { "\(showId)_s\(seasonNumber)" }

    func splits(showId: Int, seasonNumber: Int) -> [CustomSeasonSplit] {
        (allSplits[Self.key(showId: showId, seasonNumber: seasonNumber)] ?? []).sorted { $0.startEpisode < $1.startEpisode }
    }

    func setSplits(_ splits: [CustomSeasonSplit], showId: Int, seasonNumber: Int) {
        let key = Self.key(showId: showId, seasonNumber: seasonNumber)
        if splits.isEmpty {
            allSplits.removeValue(forKey: key)
        } else {
            allSplits[key] = splits
        }
        save()
    }

    /// Wholesale-replaces every split — same semantics as
    /// LibraryManager/GingaLibraryManager's own restore(_:), used by
    /// BackupManager.
    func restore(_ splits: [String: [CustomSeasonSplit]]) {
        allSplits = splits
        save()
    }

    private func save() {
        guard let encoded = try? JSONEncoder().encode(allSplits) else { return }
        try? encoded.write(to: fileURL, options: .atomic)
    }
}
