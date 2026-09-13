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
    case invalidResponse

    var errorDescription: String? {
        "Impossibile contattare MyAnimeList."
    }
}

final class MyAnimeListService {
    static let shared = MyAnimeListService()
    private init() {}

    private let baseURL = "https://api.jikan.moe/v4"

    func searchManga(query: String) async throws -> [MALMangaResult] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/manga?q=\(encoded)&limit=20") else {
            throw MyAnimeListError.invalidResponse
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MyAnimeListError.invalidResponse
        }

        return try JSONDecoder().decode(MALSearchResponse.self, from: data).data
    }
}
