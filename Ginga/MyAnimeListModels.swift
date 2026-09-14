//
//  MyAnimeListModels.swift
//  Hoshi
//
//  Response shapes for Jikan (https://jikan.moe) — the free, unofficial REST
//  API over MyAnimeList's own data. No API key needed; Jikan asks callers to
//  stay under ~3 requests/second and ~60/minute, which a simple search box
//  never gets close to.
//

import Foundation

struct MALSearchResponse: Codable {
    let data: [MALMangaResult]
}

struct MALMangaResult: Codable, Identifiable {
    let malId: Int
    let title: String
    let titleEnglish: String?
    let images: MALImages
    let synopsis: String?
    let score: Double?
    let chapters: Int?
    let volumes: Int?
    let status: String?
    /// "Manga", "Manhwa", "Manhua", "Novel", "One-shot", "Doujinshi", "OEL"…
    /// Used to decide whether Comic Vine's own (irrelevant) hits for the same
    /// title should be suppressed — see MangaDiscoverView.performSearch.
    let type: String?

    var id: Int { malId }

    /// Prefers the English title when it differs from the native one — same
    /// idea as TMDB's own title fallback elsewhere in Hoshi.
    var displayTitle: String { titleEnglish ?? title }

    enum CodingKeys: String, CodingKey {
        case title, images, synopsis, score, chapters, volumes, status, type
        case malId = "mal_id"
        case titleEnglish = "title_english"
    }
}

struct MALImages: Codable {
    let jpg: MALImageSet
}

struct MALImageSet: Codable {
    let imageUrl: String?
    let largeImageUrl: String?

    enum CodingKeys: String, CodingKey {
        case imageUrl = "image_url"
        case largeImageUrl = "large_image_url"
    }
}
