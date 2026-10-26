//
//  TMDBModels.swift
//  Hoshi
//
//  Trimmed-down TMDB response models. Everything gets normalized into
//  MediaCardItem so the hero, the browse rows and the search results can
//  all share the same card view regardless of which endpoint produced them.
//

import Foundation

enum MediaKind: Hashable {
    case movie
    case tv
}

struct MediaCardItem: Identifiable, Hashable {
    let id: Int
    let title: String
    let posterPath: String?
    let backdropPath: String?
    let mediaType: MediaKind
    let year: String?
    let voteAverage: Double?
    /// Only populated for search results — used by the search filters. Rows
    /// don't need it, so it defaults to empty/zero there.
    let genreIds: [Int]
    let popularity: Double

    init(
        id: Int,
        title: String,
        posterPath: String?,
        backdropPath: String?,
        mediaType: MediaKind,
        year: String?,
        voteAverage: Double?,
        genreIds: [Int] = [],
        popularity: Double = 0
    ) {
        self.id = id
        self.title = title
        self.posterPath = posterPath
        self.backdropPath = backdropPath
        self.mediaType = mediaType
        self.year = year
        self.voteAverage = voteAverage
        self.genreIds = genreIds
        self.popularity = popularity
    }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }

    var fullBackdropURL: URL? {
        guard let backdropPath else { return nil }
        return URL(string: "\(TMDBService.backdropImageBaseURL)\(backdropPath)")
    }
}

func tmdbYear(from dateString: String?) -> String? {
    guard let dateString, dateString.count >= 4 else { return nil }
    return String(dateString.prefix(4))
}

// MARK: - Multi-search / trending (mixed movie+tv+person results)

struct TMDBSearchResponse: Codable {
    let results: [TMDBSearchResult]
    /// Only read by /search/multi's own pagination (the "Carica altri
    /// risultati" button) — optional so every other endpoint that decodes
    /// into this (trending) is unaffected either way.
    let totalPages: Int?

    enum CodingKeys: String, CodingKey {
        case results
        case totalPages = "total_pages"
    }
}

struct TMDBSearchResult: Codable {
    let id: Int
    let mediaType: String
    let title: String?
    let name: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let genreIds: [Int]?
    let popularity: Double?

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
        case title, name
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case genreIds = "genre_ids"
        case popularity
    }

    var isMovie: Bool { mediaType == "movie" }
    var isTVShow: Bool { mediaType == "tv" }

    /// nil for anything that isn't a movie or TV show (e.g. TMDB "person" hits).
    var asMediaCardItem: MediaCardItem? {
        guard isMovie || isTVShow else { return nil }
        return MediaCardItem(
            id: id,
            title: title ?? name ?? "Titolo sconosciuto",
            posterPath: posterPath,
            backdropPath: backdropPath,
            mediaType: isMovie ? .movie : .tv,
            year: tmdbYear(from: releaseDate ?? firstAirDate),
            voteAverage: voteAverage,
            genreIds: genreIds ?? [],
            popularity: popularity ?? 0
        )
    }
}

// MARK: - Movie-only lists (now playing, popular)

struct TMDBMovieListResponse: Codable {
    let results: [TMDBMovie]
}

struct TMDBMovie: Codable {
    let id: Int
    let title: String
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let voteAverage: Double?
    let genreIds: [Int]?
    let popularity: Double?

    enum CodingKeys: String, CodingKey {
        case id, title
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case voteAverage = "vote_average"
        case genreIds = "genre_ids"
        case popularity
    }

    var asMediaCardItem: MediaCardItem {
        MediaCardItem(
            id: id,
            title: title,
            posterPath: posterPath,
            backdropPath: backdropPath,
            mediaType: .movie,
            year: tmdbYear(from: releaseDate),
            voteAverage: voteAverage,
            genreIds: genreIds ?? [],
            popularity: popularity ?? 0
        )
    }
}

// MARK: - TV-only lists (popular, anime discover)

struct TMDBTVListResponse: Codable {
    let results: [TMDBTVShow]
}

struct TMDBTVShow: Codable {
    let id: Int
    let name: String
    let posterPath: String?
    let backdropPath: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let genreIds: [Int]?
    let popularity: Double?

    enum CodingKeys: String, CodingKey {
        case id, name
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case genreIds = "genre_ids"
        case popularity
    }

    var asMediaCardItem: MediaCardItem {
        MediaCardItem(
            id: id,
            title: name,
            posterPath: posterPath,
            backdropPath: backdropPath,
            mediaType: .tv,
            year: tmdbYear(from: firstAirDate),
            voteAverage: voteAverage,
            genreIds: genreIds ?? [],
            popularity: popularity ?? 0
        )
    }
}

// MARK: - Title logo artwork (shown in the hero instead of hand-typed text)

struct TMDBImagesResponse: Codable {
    let logos: [TMDBImage]?
}

struct TMDBImage: Codable {
    let filePath: String
    let iso6391: String?

    enum CodingKeys: String, CodingKey {
        case filePath = "file_path"
        case iso6391 = "iso_639_1"
    }
}

// MARK: - Trailers / videos

struct TMDBVideosResponse: Codable {
    let results: [TMDBVideo]
}

struct TMDBVideo: Codable, Identifiable, Hashable {
    let id: String
    let key: String
    let name: String
    let site: String
    let type: String
    let official: Bool
    let publishedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, key, name, site, type, official
        case publishedAt = "published_at"
    }

    var publishedDate: Date? {
        guard let publishedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: publishedAt) ?? {
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: publishedAt)
        }()
    }
}

extension Array where Element == TMDBVideo {
    /// The one trailer worth showing: an official YouTube trailer if TMDB
    /// has one on file, otherwise any YouTube trailer, otherwise a teaser —
    /// used both by the detail screen's play button and by Discover's
    /// "latest trailers" row.
    var bestTrailer: TMDBVideo? {
        let youtube = filter { $0.site == "YouTube" }
        return youtube.first { $0.official && $0.type == "Trailer" }
            ?? youtube.first { $0.type == "Trailer" }
            ?? youtube.first { $0.type == "Teaser" }
    }
}

/// A poster paired with the trailer TMDB has for it — what Discover's
/// "Ultimi trailer" row shows, distinct from a plain MediaCardItem so the
/// row can carry a play icon straight on the poster.
struct TrailerCardItem: Identifiable, Hashable {
    let item: MediaCardItem
    let video: TMDBVideo
    let publishedAt: Date

    var id: String { video.id }
}
