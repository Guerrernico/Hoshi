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
//  Verified against a live response with a real key — request shape and the
//  ComicVineVolume field names in ComicVineModels.swift match exactly.
//

import Foundation

enum ComicVineError: LocalizedError {
    case invalidURL
    case badStatus(Int)
    case apiError(String)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL di ricerca non valido."
        case .badStatus(let code): return "Comic Vine ha risposto con codice \(code)."
        case .apiError(let message): return "Comic Vine: \(message)"
        case .decodingFailed: return "Risposta di Comic Vine in un formato inatteso."
        }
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
            throw ComicVineError.invalidURL
        }

        var request = URLRequest(url: url)
        // Comic Vine blocks requests with a generic/empty User-Agent.
        request.setValue(URLSession.randomUserAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ComicVineError.badStatus(-1) }
        guard (200...299).contains(http.statusCode) else { throw ComicVineError.badStatus(http.statusCode) }

        let decoded: ComicVineSearchResponse
        do {
            decoded = try JSONDecoder().decode(ComicVineSearchResponse.self, from: data)
        } catch {
            throw ComicVineError.decodingFailed
        }

        // Comic Vine reports application-level errors (invalid key, bad
        // request, rate limit) in the body, not always via the HTTP status.
        guard decoded.statusCode == 1 else { throw ComicVineError.apiError(decoded.error) }

        return decoded.results
    }
}
