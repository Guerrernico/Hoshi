//
//  AniListService.swift
//  Hoshi
//
//  Manga search backed by AniList's public GraphQL API — replaces
//  MyAnimeListService (Jikan), whose own search endpoints (not MAL itself,
//  which stayed reachable directly the whole time) hit a prolonged 504
//  outage with no fix from its maintainers in sight. No API key needed, same
//  as Jikan was — AniList's public GraphQL endpoint is open for reads.
//
//  Query/response shape verified against a live response: searching "One
//  Piece" correctly comes back format MANGA, "Solo Leveling" (manhwa) comes
//  back countryOfOrigin KR/format MANGA, "Tales of Demons and Gods" (manhua)
//  comes back countryOfOrigin CN/format MANGA — all three land in the same
//  MANGA format bucket this service filters down to.
//

import Foundation

enum AniListError: LocalizedError {
    case badStatus(Int)
    case apiError(String)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .badStatus(let code): return "AniList ha risposto con codice \(code)."
        case .apiError(let message): return "AniList: \(message)"
        case .decodingFailed: return "Risposta di AniList in un formato inatteso."
        }
    }
}

final class AniListService {
    static let shared = AniListService()
    private init() {}

    private let endpoint = URL(string: "https://graphql.anilist.co")!

    /// `type: MANGA` already scopes the search to manga/manhwa/manhua (as
    /// opposed to `type: ANIME`) — `format` is still requested so
    /// searchManga can drop Novels/One-shots, which share the same `type`
    /// but aren't what this search is meant to surface.
    private static let searchQuery = """
    query ($search: String, $perPage: Int) {
        Page(page: 1, perPage: $perPage) {
            media(search: $search, type: MANGA, sort: SEARCH_MATCH) {
                id
                title { romaji english native }
                coverImage { large medium }
                format
                countryOfOrigin
                status
                chapters
                volumes
            }
        }
    }
    """

    private struct GraphQLRequest: Encodable {
        let query: String
        let variables: Variables
        struct Variables: Encodable {
            let search: String
            let perPage: Int
        }
    }

    private struct GraphQLResponse: Decodable {
        let data: DataPayload?
        let errors: [GraphQLErrorEntry]?

        struct DataPayload: Decodable {
            let page: PageData
            enum CodingKeys: String, CodingKey { case page = "Page" }
        }
        struct PageData: Decodable {
            let media: [AniListMedia]
        }
        struct GraphQLErrorEntry: Decodable {
            let message: String
        }
    }

    func searchManga(query: String) async throws -> [AniListMedia] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(
            GraphQLRequest(query: Self.searchQuery, variables: .init(search: query, perPage: 20))
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AniListError.badStatus(-1) }

        // AniList reports GraphQL-level errors (rate limit, bad query) in the
        // body even on a non-2xx status, so decoding is tried first either way.
        guard let decoded = try? JSONDecoder().decode(GraphQLResponse.self, from: data) else {
            guard (200...299).contains(http.statusCode) else { throw AniListError.badStatus(http.statusCode) }
            throw AniListError.decodingFailed
        }

        if let message = decoded.errors?.first?.message {
            throw AniListError.apiError(message)
        }
        guard (200...299).contains(http.statusCode) else { throw AniListError.badStatus(http.statusCode) }

        let media = decoded.data?.page.media ?? []
        return media.filter { $0.format == "MANGA" }
    }
}
