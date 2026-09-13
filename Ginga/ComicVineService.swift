//
//  ComicVineService.swift
//  Hoshi
//
//  Comic search backed by Comic Vine (comicvine.gamespot.com) — the fumetti
//  equivalent of MyAnimeListService for manga. Unlike MyAnimeList's Jikan API,
//  Comic Vine requires a personal (free) API key (get one at
//  https://comicvine.gamespot.com/api/), stored below same as TMDB's own key
//  in TMDBService.swift. If `apiKey` is ever cleared, searches silently skip
//  Comic Vine instead of failing every search — the manga half keeps working
//  either way.
//
//  Untested against a real key as of writing (the request shape below
//  matches Comic Vine's own documented search endpoint, but hasn't been
//  exercised against a live response) — flag anything that looks off.
//

import Foundation

enum ComicVineError: LocalizedError {
    case invalidResponse

    var errorDescription: String? {
        "Impossibile contattare Comic Vine."
    }
}

final class ComicVineService {
    static let shared = ComicVineService()
    private init() {}

    private let apiKey = "2e2a589370fb2afd5bbf6c2634ce994e21029590"

    private let baseURL = "https://comicvine.gamespot.com/api"

    func searchComics(query: String) async throws -> [ComicVineVolume] {
        guard !apiKey.isEmpty else { return [] }

        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/search/?api_key=\(apiKey)&format=json&resources=volume&query=\(encoded)&limit=20") else {
            throw ComicVineError.invalidResponse
        }

        var request = URLRequest(url: url)
        // Comic Vine blocks requests with a generic/empty User-Agent.
        request.setValue(URLSession.randomUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw ComicVineError.invalidResponse
        }

        return try JSONDecoder().decode(ComicVineSearchResponse.self, from: data).results
    }
}
