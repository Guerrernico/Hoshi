//
//  DownloadModels.swift
//  Hoshi
//
//  Modeled after Eclipse-main's and Shirox-main's own download systems (both
//  hand-rolled, no AVAssetDownloadURLSession, JSON-file persistence — see
//  DownloadManager.swift for the full comparison), trimmed to what Hoshi
//  actually needs: no protected-provider re-resolution, no separate
//  enrichment snapshot (Hoshi already fetches poster/synopsis from TMDB on
//  demand), no pause/resume or configurable concurrency (deliberate v1 scope
//  choices — see DownloadManager.swift's header comment).
//

import Foundation

enum DownloadStatus: String, Codable {
    case queued
    case downloading
    case completed
    case failed
}

/// One saved-for-offline movie or episode. `id` is deterministic (not a
/// UUID) so re-downloading the same title/episode is naturally idempotent —
/// same convention ProgressManager's EpisodeProgressEntry uses for its own id.
struct DownloadItem: Codable, Identifiable {
    let id: String
    let tmdbId: Int
    let isMovie: Bool
    let mediaTitle: String
    let episodeTitle: String?
    let posterPath: String?
    var seasonNumber: Int?
    var episodeNumber: Int?

    /// The resolved module stream this was downloaded from — kept only for
    /// display/debugging; playback never re-touches it once `status == .completed`.
    var streamURLString: String
    var headers: [String: String]
    var isHLS: Bool

    var status: DownloadStatus
    var progress: Double = 0
    var totalBytes: Int64 = 0
    var downloadedBytes: Int64 = 0

    /// Relative to DownloadManager.downloadsDirectory — a single file either way
    /// (a plain video file, or the flat file HLSDownloader concatenates its
    /// segments into; see that file's header comment for why there's no
    /// separate local .m3u8 manifest).
    var localFileName: String?
    var errorMessage: String?

    let dateAdded: Date
    var dateCompleted: Date?

    static func id(tmdbId: Int, isMovie: Bool, seasonNumber: Int?, episodeNumber: Int?) -> String {
        if isMovie { return "dl_movie_\(tmdbId)" }
        return "dl_ep_\(tmdbId)_s\(seasonNumber ?? 0)_e\(episodeNumber ?? 0)"
    }
}

struct DownloadsData: Codable {
    var items: [DownloadItem] = []
}
