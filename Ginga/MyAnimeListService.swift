//
//  MyAnimeListService.swift
//  Hoshi
//
//  Manga search backed by MyAnimeList's data via Jikan (jikan.moe), the free
//  unofficial REST API over it — same role for Ginga's manga search as
//  TMDBService plays for Hoshi's own anime/movie search.
//

import Foundation

enum MyAnimeListError: LocalizedError {
    case invalidURL
    case badStatus(Int)
    case decodingFailed

    /// Specific rather than a blanket "can't reach MyAnimeList" — Jikan
    /// proxies live to MAL per-request for manga search, so a 504 here means
    /// MAL's own manga backend is down/slow, not necessarily anything wrong
    /// on this end (confirmed by hand: MAL anime search kept working fine
    /// through the same outage that made manga search 504 repeatedly).
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL di ricerca non valido."
        case .badStatus(let code): return "MyAnimeList ha risposto con codice \(code)."
        case .decodingFailed: return "Risposta di MyAnimeList in un formato inatteso."
        }
    }
}

final class MyAnimeListService {
    static let shared = MyAnimeListService()
    private init() {}

    private let baseURL = "https://api.jikan.moe/v4"

    func searchManga(query: String) async throws -> [MALMangaResult] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/manga?q=\(encoded)&limit=20") else {
            throw MyAnimeListError.invalidURL
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw MyAnimeListError.badStatus(-1) }
        guard (200...299).contains(http.statusCode) else { throw MyAnimeListError.badStatus(http.statusCode) }

        do {
            return try JSONDecoder().decode(MALSearchResponse.self, from: data).data
        } catch {
            throw MyAnimeListError.decodingFailed
        }
    }
}
