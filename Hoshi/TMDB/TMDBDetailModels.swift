//
//  TMDBDetailModels.swift
//  Hoshi
//
//  Models for the media detail screen — ported from LunaNew's TMDBModels.swift,
//  trimmed to the fields the detail screen actually shows.
//

import Foundation

struct TMDBGenre: Codable, Identifiable {
    let id: Int
    let name: String
}

// MARK: - Movie detail

struct TMDBMovieDetail: Codable {
    let id: Int
    let title: String
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let voteAverage: Double
    let runtime: Int?
    let genres: [TMDBGenre]
    let tagline: String?
    let releaseDates: TMDBReleaseDates?

    enum CodingKeys: String, CodingKey {
        case id, title, overview, runtime, genres, tagline
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case voteAverage = "vote_average"
        case releaseDates = "release_dates"
    }

    var fullBackdropURL: URL? {
        guard let backdropPath else { return nil }
        return URL(string: "\(TMDBService.backdropImageBaseURL)\(backdropPath)")
    }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }

    var runtimeFormatted: String {
        guard let runtime, runtime > 0 else { return "Sconosciuta" }
        let hours = runtime / 60
        let minutes = runtime % 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }

    var ageRating: String? {
        guard let releaseDates else { return nil }
        if let it = releaseDates.results.first(where: { $0.iso31661 == "IT" }) {
            if let match = it.releaseDates.first(where: { !$0.certification.isEmpty }) {
                return match.certification
            }
        }
        for result in releaseDates.results {
            if let match = result.releaseDates.first(where: { !$0.certification.isEmpty }) {
                return match.certification
            }
        }
        return nil
    }
}

struct TMDBReleaseDates: Codable {
    let results: [TMDBReleaseDateResult]
}

struct TMDBReleaseDateResult: Codable {
    let iso31661: String
    let releaseDates: [TMDBReleaseDate]

    enum CodingKeys: String, CodingKey {
        case iso31661 = "iso_3166_1"
        case releaseDates = "release_dates"
    }
}

struct TMDBReleaseDate: Codable {
    let certification: String
}

// MARK: - TV show detail (with seasons)

struct TMDBTVShowWithSeasons: Codable {
    let id: Int
    let name: String
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let firstAirDate: String?
    let lastAirDate: String?
    let voteAverage: Double
    let genres: [TMDBGenre]
    let status: String?
    let numberOfSeasons: Int?
    let numberOfEpisodes: Int?
    let seasons: [TMDBSeason]
    let contentRatings: TMDBContentRatings?
    /// Only present while the show is actively airing — powers the "prossimo
    /// episodio tra..." line in a library folder's list view.
    let nextEpisodeToAir: TMDBNextEpisodeToAir?

    enum CodingKeys: String, CodingKey {
        case id, name, overview, genres, status, seasons
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case firstAirDate = "first_air_date"
        case lastAirDate = "last_air_date"
        case voteAverage = "vote_average"
        case numberOfSeasons = "number_of_seasons"
        case numberOfEpisodes = "number_of_episodes"
        case contentRatings = "content_ratings"
        case nextEpisodeToAir = "next_episode_to_air"
    }

    var fullBackdropURL: URL? {
        guard let backdropPath else { return nil }
        return URL(string: "\(TMDBService.backdropImageBaseURL)\(backdropPath)")
    }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }

    var ageRating: String? {
        guard let contentRatings else { return nil }
        if let it = contentRatings.results.first(where: { $0.iso31661 == "IT" && !$0.rating.isEmpty }) {
            return it.rating
        }
        return contentRatings.results.first(where: { !$0.rating.isEmpty })?.rating
    }
}

struct TMDBNextEpisodeToAir: Codable {
    let airDate: String?
    let episodeNumber: Int?
    let seasonNumber: Int?

    enum CodingKeys: String, CodingKey {
        case airDate = "air_date"
        case episodeNumber = "episode_number"
        case seasonNumber = "season_number"
    }
}

struct TMDBContentRatings: Codable {
    let results: [TMDBContentRating]
}

struct TMDBContentRating: Codable {
    let iso31661: String
    let rating: String

    enum CodingKeys: String, CodingKey {
        case iso31661 = "iso_3166_1"
        case rating
    }
}

struct TMDBSeason: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let posterPath: String?
    let seasonNumber: Int
    /// Optional since it's only ever read for CustomSeasonManager's split
    /// editor (to know where the last slice ends) — nothing else here
    /// depends on it being present.
    let episodeCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name
        case posterPath = "poster_path"
        case seasonNumber = "season_number"
        case episodeCount = "episode_count"
    }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }
}

// MARK: - Season detail (episode list)

struct TMDBSeasonDetail: Codable {
    let seasonNumber: Int
    let episodes: [TMDBEpisode]

    enum CodingKeys: String, CodingKey {
        case episodes
        case seasonNumber = "season_number"
    }
}

struct TMDBEpisode: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let overview: String?
    let stillPath: String?
    let episodeNumber: Int
    let seasonNumber: Int
    let runtime: Int?
    let voteAverage: Double

    enum CodingKeys: String, CodingKey {
        case id, name, overview, runtime
        case stillPath = "still_path"
        case episodeNumber = "episode_number"
        case seasonNumber = "season_number"
        case voteAverage = "vote_average"
    }

    var fullStillURL: URL? {
        guard let stillPath else { return nil }
        return URL(string: "\(TMDBService.backdropImageBaseURL)\(stillPath)")
    }

    var runtimeFormatted: String {
        guard let runtime, runtime > 0 else { return "" }
        return "\(runtime)m"
    }
}
