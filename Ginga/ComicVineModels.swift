//
//  ComicVineModels.swift
//  Hoshi
//
//  Response shapes for Comic Vine (comicvine.gamespot.com/api) — searches
//  its "volume" resource (a comic book series, e.g. "Batman (2016)"), which
//  fits a title search much better than individual issues would.
//

import Foundation

struct ComicVineSearchResponse: Codable {
    /// 1 means OK; anything else (e.g. 100 = invalid API key) is an
    /// application-level error Comic Vine reports in the body — sometimes
    /// alongside a non-2xx HTTP status, sometimes (per their own docs) not.
    let statusCode: Int
    let error: String
    let results: [ComicVineVolume]
    /// Pagination counters — optional so a response missing any of them still
    /// decodes, falling back to "a full page probably means there's more".
    let numberOfTotalResults: Int?
    let numberOfPageResults: Int?
    let offset: Int?

    enum CodingKeys: String, CodingKey {
        case statusCode = "status_code"
        case error, results, offset
        case numberOfTotalResults = "number_of_total_results"
        case numberOfPageResults = "number_of_page_results"
    }
}

struct ComicVineVolume: Codable, Identifiable {
    let id: Int
    let name: String
    let startYear: String?
    let countOfIssues: Int?
    let publisher: ComicVinePublisher?
    let image: ComicVineImage?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case id, name, publisher, image, description
        case startYear = "start_year"
        case countOfIssues = "count_of_issues"
    }
}

struct ComicVinePublisher: Codable {
    let name: String?
}

struct ComicVineImage: Codable {
    let mediumUrl: String?
    let smallUrl: String?

    enum CodingKeys: String, CodingKey {
        case mediumUrl = "medium_url"
        case smallUrl = "small_url"
    }
}

/// The `/volume/4050-<id>/` detail resource — separate from
/// ComicVineVolume (the `/search/` result shape) since it's a different
/// endpoint with a singular `results` object rather than an array, and
/// only fetched for GingaMetadataCache's author/ongoing-or-finished info,
/// not for search results.
struct ComicVineVolumeDetailResponse: Codable {
    let results: ComicVineVolumeDetail
}

struct ComicVineVolumeDetail: Codable {
    let startYear: String?
    let countOfIssues: Int?
    let people: [ComicVinePerson]?
    let lastIssue: ComicVineIssueRef?
    /// Comic Vine has no genre/tag concept at all for a volume — its most
    /// prominent recurring characters are used as the closest equivalent
    /// (see ComicVineService.fetchExtraInfo, which sorts these by
    /// `count`, an appearance tally the search endpoint doesn't include).
    let characters: [ComicVineCharacter]?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case startYear = "start_year"
        case countOfIssues = "count_of_issues"
        case people
        case lastIssue = "last_issue"
        case characters
        case description
    }
}

struct ComicVinePerson: Codable {
    let name: String?
}

struct ComicVineCharacter: Codable {
    let name: String?
    /// A string in Comic Vine's own response ("1269"), not a number.
    let count: String?
}

struct ComicVineIssueRef: Codable {
    let id: Int
}

/// The `/issue/4000-<id>/` detail resource — only `cover_date` is ever
/// requested from it (see ComicVineService.fetchExtraInfo), to tell how
/// recently a volume's last listed issue actually shipped.
struct ComicVineIssueDetailResponse: Codable {
    let results: ComicVineIssueDetail
}

struct ComicVineIssueDetail: Codable {
    let coverDate: String?

    enum CodingKeys: String, CodingKey {
        case coverDate = "cover_date"
    }
}

/// The `/issues/` list resource — used only for "recently updated" (see
/// ComicVineService.recentlyUpdatedComics), sorted by store date across
/// every volume Comic Vine tracks rather than scoped to one. Separate from
/// ComicVineSearchResponse/ComicVineVolume above since this is a different
/// resource (issues, not volumes) with its own field shape.
struct ComicVineIssuesResponse: Codable {
    let statusCode: Int
    let error: String
    let results: [ComicVineIssueSummary]

    enum CodingKeys: String, CodingKey {
        case statusCode = "status_code"
        case error, results
    }
}

struct ComicVineIssueSummary: Codable {
    let name: String?
    let issueNumber: String?
    let volume: ComicVineVolumeRef?
    let image: ComicVineImage?

    enum CodingKeys: String, CodingKey {
        case name, volume, image
        case issueNumber = "issue_number"
    }
}

/// The bare id+name Comic Vine embeds on an issue's own `volume` field —
/// distinct from ComicVineIssueRef (id only, used the other direction: a
/// volume's reference to its own last issue).
struct ComicVineVolumeRef: Codable {
    let id: Int
    let name: String?
}
