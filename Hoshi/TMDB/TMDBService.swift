//
//  TMDBService.swift
//  Hoshi
//
//  Same TMDB multi-search approach as LunaNew: hit /search/multi and keep
//  only movie/TV results (TMDB also returns "person" hits we don't want).
//

import Foundation

final class TMDBService {
    static let shared = TMDBService()

    static let baseURL = "https://api.themoviedb.org/3"
    static let imageBaseURL = "https://image.tmdb.org/t/p/original"

    /// Same public TMDB v3 key used across the Eclipse/Luna app family.
    private let apiKey = "738b4edd0a156cc126dc4a4b8aea4aca"
    private let language = "it-IT"

    private init() {}

    func searchMulti(query: String) async throws -> [TMDBSearchResult] {
        guard !query.isEmpty else { return [] }

        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let urlString = "\(Self.baseURL)/search/multi?api_key=\(apiKey)&query=\(encodedQuery)&language=\(language)&include_adult=false"

        guard let url = URL(string: urlString) else {
            throw TMDBError.invalidURL
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(TMDBSearchResponse.self, from: data)
            return response.results.filter { $0.isMovie || $0.isTVShow }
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
