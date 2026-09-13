//
//  PlayerModels.swift
//  Hoshi
//
//  Ported from Shirox's Models/SkipSegments.swift and Models/StreamResult.swift,
//  plus a new HoshiPlaybackRequest that plays the role of Shirox's
//  PlayerContext/StreamResult combined — trimmed to what Hoshi actually has
//  (TMDB id + season/episode, no AniList/MAL/Jellyfin fields).
//

import Foundation

// MARK: - Skip segments (intro/recap/credits/preview)

enum SkipSegmentType: String, CaseIterable, Hashable {
    case intro, recap, credits, preview

    var label: String {
        switch self {
        case .intro:   return "Salta Intro"
        case .recap:   return "Salta Recap"
        case .credits: return "Salta Titoli di Coda"
        case .preview: return "Salta Anteprima"
        }
    }
}

struct SkipSegments {
    struct Segment {
        let startMs: Double?  // nil = from the start of the episode
        let endMs: Double
    }

    var intro: Segment?
    var recap: Segment?
    var credits: Segment?
    var preview: Segment?

    func segment(for type: SkipSegmentType) -> Segment? {
        switch type {
        case .intro:   return intro
        case .recap:   return recap
        case .credits: return credits
        case .preview: return preview
        }
    }
}

// MARK: - Subtitles

struct SubtitleTrack: Identifiable, Equatable, Hashable {
    let id: UUID
    let title: String
    let url: URL
    let headers: [String: String]

    init(title: String, url: URL, headers: [String: String] = [:]) {
        self.id = UUID()
        self.title = title
        self.url = url
        self.headers = headers
    }
}

// MARK: - Alternate stream (a different server for the same episode/movie)

struct HoshiAlternateStream: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
    let headers: [String: String]
}

// MARK: - Playback request

/// Everything HoshiVideoPlayerView needs to start playing one stream, plus enough
/// context (tmdbId/season/episode) to save progress via ProgressManager and to
/// resolve the next episode from the same module.
struct HoshiPlaybackRequest: Identifiable {
    let id = UUID()
    var title: String
    var url: URL
    var headers: [String: String]
    var subtitle: URL?
    var subtitleHeaders: [String: String] = [:]
    var allSubtitles: [SubtitleTrack] = []
    /// Every server this stream could also play from (including the one currently
    /// playing) — powers the bottom bar's "Fonte" menu. Fixed at creation time.
    var allStreams: [HoshiAlternateStream] = []

    let isMovie: Bool
    let tmdbId: Int
    let mediaTitle: String
    var seasonNumber: Int?
    var episodeNumber: Int?
}

enum HoshiStreamLoadDirection {
    case next
    case refetchCurrent
}

typealias HoshiStreamLoader = (HoshiStreamLoadDirection) async -> HoshiPlaybackRequest?
