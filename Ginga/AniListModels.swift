//
//  AniListModels.swift
//  Hoshi
//
//  Response shapes for AniList's public GraphQL API (graphql.anilist.co) —
//  manga search backend for Ginga, replacing MyAnimeList/Jikan after Jikan's
//  own search endpoints hit a prolonged 504 outage (direct by-ID lookups kept
//  working the whole time, so it wasn't MAL itself — confirmed against
//  jikan-me/jikan-rest#612 upstream) with no fix in sight.
//

import Foundation

struct AniListMedia: Decodable, Identifiable {
    let id: Int
    let title: AniListTitle
    let coverImage: AniListCoverImage
    /// "MANGA", "NOVEL" or "ONE_SHOT" — AniList tags manga, manhwa AND
    /// manhua all under the same "MANGA" value (they're only distinguished
    /// by `countryOfOrigin`), which is what AniListService filters results
    /// down to.
    let format: String?
    /// "JP", "KR", "CN"… — not shown directly, just useful context for why
    /// a given result counts as manga/manhwa/manhua.
    let countryOfOrigin: String?
    let status: String?
    let chapters: Int?
    let volumes: Int?

    /// Prefers the English title, same fallback order used for TMDB/MAL
    /// titles elsewhere in Hoshi.
    var displayTitle: String { title.english ?? title.romaji ?? title.native ?? "Titolo sconosciuto" }

    /// AniList's own status is an all-caps enum string ("RELEASING",
    /// "FINISHED"…) — not fit to show as-is.
    var friendlyStatus: String? {
        switch status {
        case "FINISHED": return "Completato"
        case "RELEASING": return "In corso"
        case "NOT_YET_RELEASED": return "Non ancora rilasciato"
        case "CANCELLED": return "Cancellato"
        case "HIATUS": return "In pausa"
        default: return nil
        }
    }
}

struct AniListTitle: Decodable {
    let romaji: String?
    let english: String?
    let native: String?
}

struct AniListCoverImage: Decodable {
    let large: String?
    let medium: String?
}
