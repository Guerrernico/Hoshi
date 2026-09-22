//
//  ComicVineService.swift
//  Hoshi
//
//  Comic search backed by Comic Vine (comicvine.gamespot.com) — the fumetti
//  equivalent of AniListService for manga. Unlike AniList's GraphQL API,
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

    private static let searchPageSize = 20

    /// One page of results plus whether Comic Vine has more after it —
    /// derived from its own offset/total counters when present, otherwise a
    /// full page is taken to mean there's probably another one.
    func searchComics(query: String, page: Int = 1) async throws -> (items: [ComicVineVolume], hasMore: Bool) {
        guard !apiKey.isEmpty else { return ([], false) }

        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(baseURL)/search/?api_key=\(apiKey)&format=json&resources=volume&query=\(encoded)&limit=\(Self.searchPageSize)&page=\(page)") else {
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

        let hasMore: Bool
        if let total = decoded.numberOfTotalResults {
            let offset = decoded.offset ?? (page - 1) * Self.searchPageSize
            hasMore = offset + (decoded.numberOfPageResults ?? decoded.results.count) < total
        } else {
            hasMore = decoded.results.count >= Self.searchPageSize
        }
        return (decoded.results, hasMore)
    }

    /// Author + release year + ongoing-or-finished for GingaDetailView's
    /// info lines and library rows (see GingaMetadataCache, which caches
    /// this). Comic Vine has no ongoing/finished flag at all, unlike
    /// AniList's own `status` — inferred instead from how recently the
    /// volume's own last listed issue actually shipped (a second request,
    /// since the volume resource only ever embeds a bare id/name/number
    /// reference to it, not its date): nothing in ~18 months is treated as
    /// finished, generously wide since creator-owned/indie books ship far
    /// less regularly than a monthly corporate series. A one-issue volume
    /// has nothing to check recency against and is just trivially done.
    /// Silently nil on any failure — this is decoration, not something
    /// worth surfacing an error for.
    func fetchExtraInfo(id: Int) async -> GingaExtraInfo? {
        guard !apiKey.isEmpty else { return nil }

        guard let volumeURL = URL(string: "\(baseURL)/volume/4050-\(id)/?api_key=\(apiKey)&format=json&field_list=start_year,count_of_issues,people,last_issue,characters,description") else {
            return nil
        }
        var volumeRequest = URLRequest(url: volumeURL)
        volumeRequest.setValue(URLSession.randomUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (volumeData, volumeResponse) = try? await URLSession.shared.data(for: volumeRequest),
              let volumeHTTP = volumeResponse as? HTTPURLResponse, (200...299).contains(volumeHTTP.statusCode),
              let volumeDecoded = try? JSONDecoder().decode(ComicVineVolumeDetailResponse.self, from: volumeData) else {
            return nil
        }

        let volume = volumeDecoded.results
        let startYear = volume.startYear.flatMap { Int($0) }
        let author = volume.people?.first?.name

        // Sorted by appearance count (a string in Comic Vine's own
        // response) since the order volumes list characters in isn't
        // otherwise meaningful — top 5 mirrors AniList's own genre lists,
        // which rarely run much longer than that either.
        let tags = (volume.characters ?? [])
            .compactMap { character -> (String, Int)? in
                guard let name = character.name else { return nil }
                return (name, Int(character.count ?? "") ?? 0)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(5)
            .map(\.0)

        let synopsis = volume.description?.strippingGingaHTML
        let synopsisText = (synopsis?.isEmpty ?? true) ? nil : synopsis

        guard let lastIssue = volume.lastIssue, (volume.countOfIssues ?? 0) > 1 else {
            let isOneShot = (volume.countOfIssues ?? 0) <= 1
            return GingaExtraInfo(
                author: author, startYear: startYear, endYear: isOneShot ? startYear : nil,
                isOngoing: isOneShot ? false : nil, tags: tags, synopsis: synopsisText
            )
        }

        guard let issueURL = URL(string: "\(baseURL)/issue/4000-\(lastIssue.id)/?api_key=\(apiKey)&format=json&field_list=cover_date") else {
            return GingaExtraInfo(author: author, startYear: startYear, endYear: nil, isOngoing: nil, tags: tags, synopsis: synopsisText)
        }
        var issueRequest = URLRequest(url: issueURL)
        issueRequest.setValue(URLSession.randomUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (issueData, issueResponse) = try? await URLSession.shared.data(for: issueRequest),
              let issueHTTP = issueResponse as? HTTPURLResponse, (200...299).contains(issueHTTP.statusCode),
              let issueDecoded = try? JSONDecoder().decode(ComicVineIssueDetailResponse.self, from: issueData),
              let coverDate = issueDecoded.results.coverDate,
              let parsedDate = Self.coverDateFormatter.date(from: coverDate) else {
            return GingaExtraInfo(author: author, startYear: startYear, endYear: nil, isOngoing: nil, tags: tags, synopsis: synopsisText)
        }

        let daysSinceLastIssue = Date().timeIntervalSince(parsedDate) / 86400
        let isOngoing = daysSinceLastIssue < 548
        let endYear = isOngoing ? nil : Calendar.current.component(.year, from: parsedDate)
        return GingaExtraInfo(author: author, startYear: startYear, endYear: endYear, isOngoing: isOngoing, tags: tags, synopsis: synopsisText)
    }

    /// Fumetti "aggiornati di recente" for MangaDiscoverView's idle Scopri
    /// screen — Comic Vine has no per-volume "recently updated" concept the
    /// way AniList's own `sort: UPDATED_AT_DESC` does (see
    /// AniListService.recentlyUpdatedManga), so this instead sorts
    /// individual issues by store date and keeps only the first (most
    /// recent) issue seen per volume — that volume's card then shows its
    /// newest issue's own cover. Over-fetches (`limit` issues fetched is
    /// several times the number of volumes actually wanted) since a
    /// handful of prolific ongoing series can otherwise crowd out
    /// everything else before dedup gets down to `limit` distinct volumes.
    /// Silently empty on any failure, same as search — this is a browse
    /// row, not a result worth surfacing an error for.
    func recentlyUpdatedComics(limit: Int = 20) async -> [GingaSearchResult] {
        guard !apiKey.isEmpty else { return [] }
        guard let url = URL(string: "\(baseURL)/issues/?api_key=\(apiKey)&format=json&sort=store_date:desc&field_list=name,issue_number,volume,image&limit=\(limit * 5)") else {
            return []
        }
        var request = URLRequest(url: url)
        request.setValue(URLSession.randomUserAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(ComicVineIssuesResponse.self, from: data),
              decoded.statusCode == 1 else {
            return []
        }

        var seenVolumes = Set<Int>()
        var results: [GingaSearchResult] = []
        for issue in decoded.results {
            guard let volume = issue.volume, seenVolumes.insert(volume.id).inserted else { continue }
            results.append(GingaSearchResult(recentIssue: issue, volume: volume))
            if results.count >= limit { break }
        }
        return results
    }

    private static let coverDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()
}
