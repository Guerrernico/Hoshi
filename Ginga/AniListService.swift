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
    query ($search: String, $page: Int, $perPage: Int) {
        Page(page: $page, perPage: $perPage) {
            pageInfo { hasNextPage }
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
            let page: Int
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
            let pageInfo: PageInfo?
        }
        struct PageInfo: Decodable {
            let hasNextPage: Bool?
        }
        struct GraphQLErrorEntry: Decodable {
            let message: String
        }
    }

    /// One page of results plus whether AniList has more after it — asked
    /// for by AniList's own `pageInfo.hasNextPage` rather than guessed from
    /// the count, since the Novel/One-shot filter below can leave a page
    /// with fewer than `perPage` entries even when more pages exist.
    func searchManga(query: String, page: Int = 1) async throws -> (items: [AniListMedia], hasMore: Bool) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(
            GraphQLRequest(query: Self.searchQuery, variables: .init(search: query, page: page, perPage: 20))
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
        let hasMore = decoded.data?.page.pageInfo?.hasNextPage ?? false
        return (media.filter { $0.format == "MANGA" }, hasMore)
    }

    /// Manga/manhwa/manhua "aggiornati di recente" for MangaDiscoverView's
    /// idle Scopri screen. AniList doesn't expose actual chapter-release
    /// timestamps for manga the way it does episode air dates for anime,
    /// so this leans on `sort: UPDATED_AT_DESC` (when AniList's own entry
    /// for a title was last touched) as the closest available proxy — the
    /// same trick most AniList-backed manga trackers use for a "latest
    /// updates" feed, since a new chapter is usually exactly what bumps a
    /// title's entry. `status_not: NOT_YET_RELEASED` keeps unreleased
    /// announcements (nothing to actually "update" yet) out of it.
    private static let recentlyUpdatedQuery = """
    query ($page: Int, $perPage: Int) {
        Page(page: $page, perPage: $perPage) {
            media(type: MANGA, sort: UPDATED_AT_DESC, status_not: NOT_YET_RELEASED) {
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

    private struct RecentlyUpdatedRequest: Encodable {
        let query: String
        let variables: Variables
        struct Variables: Encodable {
            let page: Int
            let perPage: Int
        }
    }

    /// Silently empty on any failure, same spirit as fetchExtraInfo — this
    /// backs a browse row, not a result worth surfacing an error for.
    func recentlyUpdatedManga(limit: Int = 20) async -> [AniListMedia] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Over-fetches a little since the client-side format == "MANGA"
        // filter below (same one searchManga applies) can drop a few Novel/
        // One-shot entries out of the page.
        guard let body = try? JSONEncoder().encode(
            RecentlyUpdatedRequest(query: Self.recentlyUpdatedQuery, variables: .init(page: 1, perPage: limit + 10))
        ) else { return [] }
        request.httpBody = body

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(GraphQLResponse.self, from: data) else {
            return []
        }

        let media = decoded.data?.page.media ?? []
        return Array(media.filter { $0.format == "MANGA" }.prefix(limit))
    }

    /// Author + release year(s) + ongoing-or-finished for GingaDetailView's
    /// info lines and library rows (see GingaMetadataCache, which caches
    /// this — it's a separate request from the search one above, not
    /// worth paying for every row of a list). Silently nil on any failure
    /// — this is decoration, not something worth surfacing an error for.
    private static let detailQuery = """
    query ($id: Int) {
        Media(id: $id, type: MANGA) {
            status
            startDate { year }
            endDate { year }
            staff(perPage: 3) { edges { node { name { full } } } }
            genres
            description(asHtml: false)
        }
    }
    """

    private struct DetailRequest: Encodable {
        let query: String
        let variables: Variables
        struct Variables: Encodable { let id: Int }
    }

    private struct DetailResponse: Decodable {
        let data: DataPayload?
        struct DataPayload: Decodable {
            let media: MediaDetail?
            enum CodingKeys: String, CodingKey { case media = "Media" }
        }
        struct MediaDetail: Decodable {
            let status: String?
            let startDate: FuzzyDate?
            let endDate: FuzzyDate?
            let staff: StaffConnection?
            let genres: [String]?
            let description: String?
        }
        struct FuzzyDate: Decodable { let year: Int? }
        struct StaffConnection: Decodable { let edges: [StaffEdge] }
        struct StaffEdge: Decodable { let node: StaffNode }
        struct StaffNode: Decodable { let name: StaffName }
        struct StaffName: Decodable { let full: String? }
    }

    func fetchExtraInfo(id: Int) async -> GingaExtraInfo? {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let body = try? JSONEncoder().encode(DetailRequest(query: Self.detailQuery, variables: .init(id: id))) else {
            return nil
        }
        request.httpBody = body

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(DetailResponse.self, from: data),
              let media = decoded.data?.media else {
            return nil
        }

        // Only the first couple of distinct staff names are kept — a long
        // manga run can list dozens of assistants/translators after the
        // actual author(s), and AniList doesn't always put "Story"/"Art"
        // ahead of them consistently enough to filter by role name.
        var seenNames = Set<String>()
        let authorNames = (media.staff?.edges ?? [])
            .compactMap(\.node.name.full)
            .filter { seenNames.insert($0).inserted }
            .prefix(2)
        let author = authorNames.isEmpty ? nil : authorNames.joined(separator: " / ")

        let isOngoing: Bool?
        if let status = media.status {
            isOngoing = !(status == "FINISHED" || status == "CANCELLED")
        } else {
            isOngoing = nil
        }

        let synopsis = media.description?.strippingGingaHTML
        return GingaExtraInfo(
            author: author,
            startYear: media.startDate?.year,
            endYear: media.endDate?.year,
            isOngoing: isOngoing,
            tags: media.genres,
            synopsis: (synopsis?.isEmpty ?? true) ? nil : synopsis
        )
    }
}
