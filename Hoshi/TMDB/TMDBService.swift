//
//  TMDBService.swift
//  Hoshi
//

import Foundation

final class TMDBService {
    static let shared = TMDBService()

    static let baseURL = "https://api.themoviedb.org/3"

    /// Right-sized image variants instead of "original" (which can be several MB per
    /// image) — this is what actually keeps card/hero art loading fast.
    static let posterImageBaseURL = "https://image.tmdb.org/t/p/w500"
    static let backdropImageBaseURL = "https://image.tmdb.org/t/p/w780"
    static let logoImageBaseURL = "https://image.tmdb.org/t/p/w500"

    private let apiKey = "ebcbf2812ae22ca5f66e6931e3ba5914"
    private let language = "it-IT"

    private init() {}

    /// Bumps URLCache.shared's limits so TMDB art (which is cacheable per its
    /// response headers) actually stays cached across scrolls and app
    /// launches instead of being re-downloaded constantly under the default,
    /// much smaller cache size.
    static func configureSharedImageCache() {
        URLCache.shared = URLCache(
            memoryCapacity: 50 * 1024 * 1024,
            diskCapacity: 250 * 1024 * 1024
        )
    }

    // MARK: - Discover screen queries

    /// Titles trending this week, mixing movies and TV shows — feeds the hero carousel.
    func trendingThisWeek() async throws -> [MediaCardItem] {
        let response: TMDBSearchResponse = try await fetchJSON(path: "/trending/all/week")
        return response.results.compactMap { $0.asMediaCardItem }
    }

    /// "Ultime uscite dei film" row.
    func nowPlayingMovies() async throws -> [MediaCardItem] {
        let response: TMDBMovieListResponse = try await fetchJSON(
            path: "/movie/now_playing",
            query: ["include_adult": "false"]
        )
        return response.results.map { $0.asMediaCardItem }
    }

    /// "Anime popolari" row — animation genre (16) originating from Japan, same approach as LunaNew.
    func popularAnime() async throws -> [MediaCardItem] {
        let response: TMDBTVListResponse = try await fetchJSON(
            path: "/discover/tv",
            query: [
                "with_genres": "16",
                "with_origin_country": "JP",
                "sort_by": "popularity.desc",
                "include_adult": "false"
            ]
        )
        return response.results.map { $0.asMediaCardItem }
    }

    /// "Ultime uscite anime" row — anime (genre 16, Japan) with an episode
    /// that aired within the last 30 days. Uses TMDB's `air_date` filter
    /// rather than `first_air_date` — unlike the latter (a show's debut
    /// date), `air_date.gte`/`air_date.lte` matches on ANY episode's air
    /// date, which is the closest TMDB's discover endpoint gets to "recently
    /// updated" rather than just "recently started".
    func recentlyUpdatedAnime() async throws -> [MediaCardItem] {
        let calendar = Calendar(identifier: .gregorian)
        let today = Date()
        let since = calendar.date(byAdding: .day, value: -30, to: today) ?? today

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.calendar = calendar
        formatter.timeZone = TimeZone(identifier: "UTC")

        let response: TMDBTVListResponse = try await fetchJSON(
            path: "/discover/tv",
            query: [
                "with_genres": "16",
                "with_origin_country": "JP",
                "air_date.gte": formatter.string(from: since),
                "air_date.lte": formatter.string(from: today),
                "sort_by": "popularity.desc",
                "include_adult": "false"
            ]
        )
        return response.results.map { $0.asMediaCardItem }
    }

    /// "Film popolari" row.
    func popularMovies() async throws -> [MediaCardItem] {
        let response: TMDBMovieListResponse = try await fetchJSON(
            path: "/movie/popular",
            query: ["include_adult": "false"]
        )
        return response.results.map { $0.asMediaCardItem }
    }

    /// "Serie TV popolari" row.
    func popularTVShows() async throws -> [MediaCardItem] {
        let response: TMDBTVListResponse = try await fetchJSON(
            path: "/tv/popular",
            query: ["include_adult": "false"]
        )
        return response.results.map { $0.asMediaCardItem }
    }

    /// A random title pulled from a random page of TMDB's popularity-sorted
    /// discover catalog — thousands of movies/shows rather than just the
    /// ~20-item trending list, since that's the biggest pool TMDB's API
    /// actually exposes for this (there's no "any of everything" endpoint).
    ///
    /// When `filters` is active, each sampled page's ~20 results are run
    /// through the exact same client-side filter the search grid uses, and a
    /// handful of different random pages are tried before giving up — there's
    /// no server-side way to ask TMDB's discover endpoint for "a random title
    /// matching this multi-year selection" (its year params only take one
    /// value), so this is a best-effort sampling, not an exhaustive search.
    /// Returning `nil` after every attempt comes back empty is an expected,
    /// normal outcome for a narrow filter combination, not an error.
    func randomTitle(matching filters: SearchFilterConfiguration = SearchFilterConfiguration()) async throws -> MediaCardItem? {
        let attempts = filters.isActive ? 8 : 1

        for _ in 0..<attempts {
            let page = Int.random(in: 1...200)
            let items: [MediaCardItem]

            if Bool.random() {
                let response: TMDBMovieListResponse = try await fetchJSON(
                    path: "/discover/movie",
                    query: ["sort_by": "popularity.desc", "page": "\(page)", "include_adult": "false"]
                )
                items = response.results.map(\.asMediaCardItem)
            } else {
                let response: TMDBTVListResponse = try await fetchJSON(
                    path: "/discover/tv",
                    query: ["sort_by": "popularity.desc", "page": "\(page)", "include_adult": "false"]
                )
                items = response.results.map(\.asMediaCardItem)
            }

            let candidates = filters.isActive ? filters.apply(to: items) : items
            if let match = candidates.randomElement() {
                return match
            }
        }

        return nil
    }

    /// "Ti potrebbe piacere anche" row on a title's own detail screen —
    /// TMDB's own recommendation engine for that specific title, not a
    /// generic popularity list.
    func movieRecommendations(id: Int) async throws -> [MediaCardItem] {
        let response: TMDBMovieListResponse = try await fetchJSON(path: "/movie/\(id)/recommendations")
        return response.results.map(\.asMediaCardItem)
    }

    /// Same as `movieRecommendations(id:)`, for a TV show.
    func tvRecommendations(id: Int) async throws -> [MediaCardItem] {
        let response: TMDBTVListResponse = try await fetchJSON(path: "/tv/\(id)/recommendations")
        return response.results.map(\.asMediaCardItem)
    }

    /// Trailers/teasers TMDB has on file for a movie — feeds the detail
    /// screen's play button. `include_video_language` is required here for
    /// the same reason `titleLogoURL` needs `include_image_language`: this
    /// endpoint only returns videos matching the request's `language`
    /// (it-IT) unless told otherwise, and most titles (e.g. Black Clover)
    /// have no Italian-dubbed trailer on file at all — just the original
    /// English one, which it-IT alone silently filters out to an empty list.
    func movieVideos(id: Int) async throws -> [TMDBVideo] {
        let response: TMDBVideosResponse = try await fetchJSON(
            path: "/movie/\(id)/videos",
            query: ["include_video_language": "it,en,null"]
        )
        return response.results
    }

    /// Same as `movieVideos(id:)`, for a TV show.
    func tvVideos(id: Int) async throws -> [TMDBVideo] {
        let response: TMDBVideosResponse = try await fetchJSON(
            path: "/tv/\(id)/videos",
            query: ["include_video_language": "it,en,null"]
        )
        return response.results
    }

    /// Discover's "Ultimi trailer" row. TMDB has no single "latest trailers
    /// across everything" endpoint (its own themoviedb.org/trailers page
    /// isn't backed by the public API either) — this samples now-playing
    /// movies and on-the-air TV shows, the titles most likely to have a
    /// freshly-published trailer, fetches each one's videos concurrently,
    /// keeps the best YouTube trailer found per title, and sorts by publish
    /// date. Best-effort: a title with no trailer on file is just dropped,
    /// not an error.
    func latestTrailers() async -> [TrailerCardItem] {
        guard
            let movies: TMDBMovieListResponse = try? await fetchJSON(path: "/movie/now_playing", query: ["include_adult": "false"]),
            let shows: TMDBTVListResponse = try? await fetchJSON(path: "/tv/on_the_air", query: ["include_adult": "false"])
        else {
            return []
        }

        let candidates = Array((movies.results.map(\.asMediaCardItem) + shows.results.map(\.asMediaCardItem)).prefix(16))

        return await withTaskGroup(of: TrailerCardItem?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let videos = try? await (candidate.mediaType == .movie
                        ? self.movieVideos(id: candidate.id)
                        : self.tvVideos(id: candidate.id))
                    guard let trailer = videos?.bestTrailer, let publishedAt = trailer.publishedDate else { return nil }
                    return TrailerCardItem(item: candidate, video: trailer, publishedAt: publishedAt)
                }
            }

            var results: [TrailerCardItem] = []
            for await result in group {
                if let result { results.append(result) }
            }
            return Array(results.sorted { $0.publishedAt > $1.publishedAt }.prefix(12))
        }
    }

    // MARK: - Detail screen queries

    func movieDetail(id: Int) async throws -> TMDBMovieDetail {
        try await fetchJSON(path: "/movie/\(id)", query: ["append_to_response": "release_dates"])
    }

    func tvShowDetail(id: Int) async throws -> TMDBTVShowWithSeasons {
        try await fetchJSON(path: "/tv/\(id)", query: ["append_to_response": "content_ratings"])
    }

    func seasonDetail(tvShowId: Int, seasonNumber: Int) async throws -> TMDBSeasonDetail {
        try await fetchJSON(path: "/tv/\(tvShowId)/season/\(seasonNumber)")
    }

    /// The title's official logo artwork, if TMDB has one on file — this is
    /// what the hero shows instead of a hand-typed title.
    func titleLogoURL(for item: MediaCardItem) async -> URL? {
        let path = item.mediaType == .movie ? "/movie/\(item.id)/images" : "/tv/\(item.id)/images"
        guard
            let response: TMDBImagesResponse = try? await fetchJSON(
                path: path,
                query: ["include_image_language": "it,en,null"]
            ),
            let logos = response.logos,
            !logos.isEmpty
        else {
            return nil
        }

        let logo = logos.first { $0.iso6391 == "it" }
            ?? logos.first { $0.iso6391 == "en" }
            ?? logos.first { $0.iso6391 == nil }
            ?? logos.first

        guard let filePath = logo?.filePath else { return nil }
        return URL(string: "\(Self.logoImageBaseURL)\(filePath)")
    }

    /// Looks up a movie's IMDB id — used only by SkipTimestampsService's
    /// "introdb.app" fallback (its other, primary source accepts a TMDB id
    /// directly and needs no lookup at all).
    func imdbId(movieId: Int) async -> String? {
        struct ExternalIdsResponse: Decodable { let imdb_id: String? }
        guard let response: ExternalIdsResponse = try? await fetchJSON(path: "/movie/\(movieId)/external_ids") else {
            return nil
        }
        return response.imdb_id
    }

    /// Looks up a TV show's IMDB id — same purpose as `imdbId(movieId:)` above.
    func imdbId(tvId: Int) async -> String? {
        struct ExternalIdsResponse: Decodable { let imdb_id: String? }
        guard let response: ExternalIdsResponse = try? await fetchJSON(path: "/tv/\(tvId)/external_ids") else {
            return nil
        }
        return response.imdb_id
    }

    func searchMulti(query: String) async throws -> [MediaCardItem] {
        try await searchMultiPage(query: query, page: 1).items
    }

    /// One page of /search/multi plus whether TMDB has any further pages
    /// after it — what the "Carica altri risultati" button under the search
    /// grid keeps asking for. A page can hold fewer than 20 usable items,
    /// since people hits are dropped by `asMediaCardItem`.
    func searchMultiPage(query: String, page: Int) async throws -> (items: [MediaCardItem], hasMore: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], false) }
        let response: TMDBSearchResponse = try await fetchJSON(
            path: "/search/multi",
            query: ["query": trimmed, "include_adult": "false", "page": "\(page)"]
        )
        let items = response.results.compactMap { $0.asMediaCardItem }
        return (items, page < (response.totalPages ?? 1))
    }

    // MARK: - Networking

    private func fetchJSON<T: Decodable>(path: String, query: [String: String] = [:]) async throws -> T {
        guard var components = URLComponents(string: Self.baseURL + path) else {
            throw TMDBError.invalidURL
        }

        var queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "language", value: language)
        ]
        for (key, value) in query {
            queryItems.append(URLQueryItem(name: key, value: value))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw TMDBError.invalidURL
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            return try JSONDecoder().decode(T.self, from: data)
        } catch let error as TMDBError {
            throw error
        } catch {
            throw TMDBError.networkError(error)
        }
    }
}

enum TMDBError: Error, LocalizedError {
    case invalidURL
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "URL non valido."
        case .networkError(let error):
            return "Errore di rete: \(error.localizedDescription)"
        }
    }
}
