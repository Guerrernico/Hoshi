//
//  AniListAccountService.swift
//  Hoshi
//
//  The authenticated half of AniList's GraphQL API — AniListService.swift
//  (Ginga's manga search) only ever does public, unauthenticated reads;
//  this one sends the signed-in user's own OAuth token (AniListAuthManager)
//  and asks for data scoped to *them* specifically (`Viewer`, their own
//  activity feed), so it's kept as its own service rather than bolted onto
//  that one. Same request/decode shape and error handling as that file,
//  for consistency.
//
//  Two separate requests, not one: `Page.activities` needs a concrete
//  `userId`, which only `Viewer.id` can supply, and GraphQL has no way to
//  feed one field's result into another field's argument within a single
//  query — so the profile fetch has to come back first.
//

import Foundation

enum AniListAccountError: LocalizedError {
    case notSignedIn
    case badStatus(Int)
    case apiError(String)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Accedi con AniList per vedere questa sezione."
        case .badStatus(let code): return "AniList ha risposto con codice \(code)."
        case .apiError(let message): return "AniList: \(message)"
        case .decodingFailed: return "Risposta di AniList in un formato inatteso."
        }
    }
}

struct AniListViewerProfile {
    let id: Int
    let name: String
    let avatarURL: String?
    let bannerURL: String?
    let scoreFormat: AniListScoreFormat
    let animeCount: Int
    let episodesWatched: Int
    let minutesWatched: Int
    let animeMeanScore: Double
    let mangaCount: Int
    let chaptersRead: Int
    let volumesRead: Int
    let mangaMeanScore: Double

    /// `minutesWatched` on its own isn't a figure anyone reasons in — the
    /// stats screen on AniList's own site always shows this as days, so
    /// this mirrors that instead of showing a raw minute count.
    var daysWatched: Double { Double(minutesWatched) / 60 / 24 }
}

/// Anime or Manga List screen, reached from AccountView. Matches AniList's
/// own `MediaType` enum values exactly, since they're sent straight through
/// as a GraphQL variable.
enum AniListMediaKind: String {
    case anime = "ANIME"
    case manga = "MANGA"
}

/// Every AniList account picks one scale, site-wide, to enter scores in
/// (Settings > Score Format there) — `MediaList.score`/`SaveMediaListEntry`
/// both always speak in whichever one the account has configured, never a
/// fixed 0-10, so the editor UI has to adapt to it instead of assuming.
enum AniListScoreFormat: String {
    case point100 = "POINT_100"
    case point10Decimal = "POINT_10_DECIMAL"
    case point10 = "POINT_10"
    case point5 = "POINT_5"
    case point3 = "POINT_3"

    var range: ClosedRange<Double> {
        switch self {
        case .point100: return 0...100
        case .point10Decimal, .point10: return 0...10
        case .point5: return 0...5
        case .point3: return 0...3
        }
    }

    var step: Double {
        self == .point10Decimal ? 0.5 : 1
    }

    func displayText(for score: Double) -> String {
        self == .point10Decimal && score.truncatingRemainder(dividingBy: 1) != 0
            ? String(format: "%.1f", score)
            : String(format: "%.0f", score)
    }
}

/// One row of an Anime List/Manga List screen.
struct AniListListEntry: Identifiable {
    let id: Int
    let status: String
    var score: Double
    let progress: Int
    let mediaId: Int
    let title: String
    let coverURL: String?
    let totalUnits: Int?
}

struct AniListActivityPreview: Identifiable {
    let id: Int
    /// AniList's own verb for this activity ("watched episode", "read
    /// chapter", ...) — sent back pre-worded per `status`, not something
    /// built from scratch here.
    let status: String
    let progress: String?
    let mediaTitle: String
    let mediaCoverURL: String?
    let mediaType: String
    let createdAt: Date
}

final class AniListAccountService {
    static let shared = AniListAccountService()
    private init() {}

    private let endpoint = URL(string: "https://graphql.anilist.co")!

    private static let viewerQuery = """
    query {
        Viewer {
            id
            name
            avatar { large }
            bannerImage
            mediaListOptions { scoreFormat }
            statistics {
                anime { count episodesWatched minutesWatched meanScore }
                manga { count chaptersRead volumesRead meanScore }
            }
        }
    }
    """

    private static let mediaListQuery = """
    query ($userId: Int, $type: MediaType) {
        MediaListCollection(userId: $userId, type: $type, status: COMPLETED) {
            lists {
                entries {
                    id
                    status
                    score
                    progress
                    media {
                        id
                        title { userPreferred }
                        coverImage { medium }
                        episodes
                        chapters
                    }
                }
            }
        }
    }
    """

    private static let updateScoreMutation = """
    mutation ($id: Int, $score: Float) {
        SaveMediaListEntry(id: $id, score: $score) {
            id
            score
        }
    }
    """

    private static let activitiesQuery = """
    query ($userId: Int, $perPage: Int) {
        Page(page: 1, perPage: $perPage) {
            activities(userId: $userId, sort: ID_DESC) {
                ... on ListActivity {
                    id
                    status
                    progress
                    createdAt
                    media { title { romaji english } coverImage { medium } type }
                }
            }
        }
    }
    """

    func fetchViewerProfile() async throws -> AniListViewerProfile {
        guard let token = await AniListAuthManager.shared.accessToken else { throw AniListAccountError.notSignedIn }

        struct Response: Decodable {
            let data: DataPayload?
            let errors: [GraphQLError]?
            struct DataPayload: Decodable {
                let viewer: ViewerPayload
                enum CodingKeys: String, CodingKey { case viewer = "Viewer" }
            }
            struct ViewerPayload: Decodable {
                let id: Int
                let name: String
                let avatar: Avatar?
                let bannerImage: String?
                let mediaListOptions: MediaListOptions?
                let statistics: Statistics?
                struct Avatar: Decodable { let large: String? }
                struct MediaListOptions: Decodable { let scoreFormat: String? }
                struct Statistics: Decodable {
                    let anime: AnimeStats?
                    let manga: MangaStats?
                    struct AnimeStats: Decodable {
                        let count: Int?
                        let episodesWatched: Int?
                        let minutesWatched: Int?
                        let meanScore: Double?
                    }
                    struct MangaStats: Decodable {
                        let count: Int?
                        let chaptersRead: Int?
                        let volumesRead: Int?
                        let meanScore: Double?
                    }
                }
            }
        }

        let decoded: Response = try await execute(query: Self.viewerQuery, variables: [String: AnyGraphQLValue](), token: token)
        guard let viewer = decoded.data?.viewer else {
            if let message = decoded.errors?.first?.message { throw AniListAccountError.apiError(message) }
            throw AniListAccountError.decodingFailed
        }

        return AniListViewerProfile(
            id: viewer.id,
            name: viewer.name,
            avatarURL: viewer.avatar?.large,
            bannerURL: viewer.bannerImage,
            scoreFormat: AniListScoreFormat(rawValue: viewer.mediaListOptions?.scoreFormat ?? "") ?? .point10,
            animeCount: viewer.statistics?.anime?.count ?? 0,
            episodesWatched: viewer.statistics?.anime?.episodesWatched ?? 0,
            minutesWatched: viewer.statistics?.anime?.minutesWatched ?? 0,
            animeMeanScore: viewer.statistics?.anime?.meanScore ?? 0,
            mangaCount: viewer.statistics?.manga?.count ?? 0,
            chaptersRead: viewer.statistics?.manga?.chaptersRead ?? 0,
            volumesRead: viewer.statistics?.manga?.volumesRead ?? 0,
            mangaMeanScore: viewer.statistics?.manga?.meanScore ?? 0
        )
    }

    func fetchRecentActivity(userId: Int, limit: Int = 5) async throws -> [AniListActivityPreview] {
        guard let token = await AniListAuthManager.shared.accessToken else { throw AniListAccountError.notSignedIn }

        struct Response: Decodable {
            let data: DataPayload?
            let errors: [GraphQLError]?
            struct DataPayload: Decodable {
                let page: PageData
                enum CodingKeys: String, CodingKey { case page = "Page" }
            }
            struct PageData: Decodable {
                let activities: [ActivityPayload]
            }
            struct ActivityPayload: Decodable {
                let id: Int?
                let status: String?
                let progress: String?
                let createdAt: Int?
                let media: MediaPayload?
                struct MediaPayload: Decodable {
                    let title: TitlePayload
                    let coverImage: CoverPayload?
                    let type: String?
                    struct TitlePayload: Decodable { let romaji: String?; let english: String? }
                    struct CoverPayload: Decodable { let medium: String? }
                }
            }
        }

        let decoded: Response = try await execute(
            query: Self.activitiesQuery,
            variables: ["userId": .int(userId), "perPage": .int(limit)],
            token: token
        )
        guard let activities = decoded.data?.page.activities else {
            if let message = decoded.errors?.first?.message { throw AniListAccountError.apiError(message) }
            throw AniListAccountError.decodingFailed
        }

        // Non-ListActivity entries (text posts, messages) come back with
        // every field nil since the inline fragment doesn't match them —
        // skipped rather than shown as an empty row.
        return activities.compactMap { entry -> AniListActivityPreview? in
            guard let id = entry.id, let status = entry.status, let media = entry.media, let createdAt = entry.createdAt else {
                return nil
            }
            return AniListActivityPreview(
                id: id,
                status: status,
                progress: entry.progress,
                mediaTitle: media.title.english ?? media.title.romaji ?? "",
                mediaCoverURL: media.coverImage?.medium,
                mediaType: media.type ?? "",
                createdAt: Date(timeIntervalSince1970: TimeInterval(createdAt))
            )
        }
    }

    func fetchMediaList(kind: AniListMediaKind, userId: Int) async throws -> [AniListListEntry] {
        guard let token = await AniListAuthManager.shared.accessToken else { throw AniListAccountError.notSignedIn }

        struct Response: Decodable {
            let data: DataPayload?
            let errors: [GraphQLError]?
            struct DataPayload: Decodable {
                let collection: CollectionPayload
                enum CodingKeys: String, CodingKey { case collection = "MediaListCollection" }
            }
            struct CollectionPayload: Decodable {
                let lists: [ListPayload]
            }
            struct ListPayload: Decodable {
                let entries: [EntryPayload]
            }
            struct EntryPayload: Decodable {
                let id: Int
                let status: String?
                let score: Double?
                let progress: Int?
                let media: MediaPayload
                struct MediaPayload: Decodable {
                    let id: Int
                    let title: TitlePayload
                    let coverImage: CoverPayload?
                    let episodes: Int?
                    let chapters: Int?
                    struct TitlePayload: Decodable { let userPreferred: String? }
                    struct CoverPayload: Decodable { let medium: String? }
                }
            }
        }

        let decoded: Response = try await execute(
            query: Self.mediaListQuery,
            variables: ["userId": .int(userId), "type": .string(kind.rawValue)],
            token: token
        )
        guard let lists = decoded.data?.collection.lists else {
            if let message = decoded.errors?.first?.message { throw AniListAccountError.apiError(message) }
            throw AniListAccountError.decodingFailed
        }

        return lists.flatMap(\.entries).map { entry in
            AniListListEntry(
                id: entry.id,
                status: entry.status ?? "CURRENT",
                score: entry.score ?? 0,
                progress: entry.progress ?? 0,
                mediaId: entry.media.id,
                title: entry.media.title.userPreferred ?? "",
                coverURL: entry.media.coverImage?.medium,
                totalUnits: kind == .anime ? entry.media.episodes : entry.media.chapters
            )
        }
    }

    @discardableResult
    func updateEntryScore(entryId: Int, score: Double) async throws -> Double {
        guard let token = await AniListAuthManager.shared.accessToken else { throw AniListAccountError.notSignedIn }

        struct Response: Decodable {
            let data: DataPayload?
            let errors: [GraphQLError]?
            struct DataPayload: Decodable {
                let entry: EntryPayload
                enum CodingKeys: String, CodingKey { case entry = "SaveMediaListEntry" }
            }
            struct EntryPayload: Decodable {
                let id: Int
                let score: Double?
            }
        }

        let decoded: Response = try await execute(
            query: Self.updateScoreMutation,
            variables: ["id": .int(entryId), "score": .double(score)],
            token: token
        )
        guard let entry = decoded.data?.entry else {
            if let message = decoded.errors?.first?.message { throw AniListAccountError.apiError(message) }
            throw AniListAccountError.decodingFailed
        }
        return entry.score ?? score
    }

    // MARK: - Request plumbing

    private struct GraphQLError: Decodable { let message: String }

    /// A tiny untyped-value box, since this service's two queries each need
    /// a differently-shaped `variables` object and Encodable doesn't do
    /// heterogeneous dictionaries on its own.
    enum AnyGraphQLValue: Encodable {
        case int(Int)
        case string(String)
        case double(Double)

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .int(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .double(let value): try container.encode(value)
            }
        }
    }

    private struct GraphQLRequest: Encodable {
        let query: String
        let variables: [String: AnyGraphQLValue]
    }

    private func execute<Response: Decodable>(
        query: String,
        variables: [String: AnyGraphQLValue],
        token: String
    ) async throws -> Response {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(GraphQLRequest(query: query, variables: variables))

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AniListAccountError.badStatus(-1) }

        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            guard (200...299).contains(http.statusCode) else { throw AniListAccountError.badStatus(http.statusCode) }
            throw AniListAccountError.decodingFailed
        }
        guard (200...299).contains(http.statusCode) else { throw AniListAccountError.badStatus(http.statusCode) }
        return decoded
    }
}
