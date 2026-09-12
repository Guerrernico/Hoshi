//
//  TMDBModels.swift
//  Hoshi
//
//  Adapted from LunaNew's TMDB models, trimmed to the fields Discover needs.
//

import Foundation

struct TMDBSearchResponse: Codable {
    let page: Int
    let results: [TMDBSearchResult]
    let totalPages: Int
    let totalResults: Int

    enum CodingKeys: String, CodingKey {
        case page, results
        case totalPages = "total_pages"
        case totalResults = "total_results"
    }
}

struct TMDBSearchResult: Codable, Identifiable {
    let id: Int
    let mediaType: String
    let title: String?
    let name: String?
    let posterPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
        case title, name
        case posterPath = "poster_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
    }

    var displayTitle: String {
        title ?? name ?? "Titolo sconosciuto"
    }

    var displayYear: String? {
        let date = releaseDate ?? firstAirDate
        guard let date, date.count >= 4 else { return nil }
        return String(date.prefix(4))
    }

    var isMovie: Bool { mediaType == "movie" }
    var isTVShow: Bool { mediaType == "tv" }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.imageBaseURL)\(posterPath)")
    }
}
