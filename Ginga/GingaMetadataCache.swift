//
//  GingaMetadataCache.swift
//  Hoshi
//
//  Author/release-year/ongoing-or-finished info for a manga or comic —
//  shown under the "Aggiungi alla libreria" button in GingaDetailView and
//  in each saved library row. Neither AniList's nor Comic Vine's by-id
//  lookup is free (Comic Vine especially: telling ongoing from finished
//  needs a second request for its last listed issue's cover date, since
//  Comic Vine has no such flag at all — see ComicVineService), and a
//  library screen can show many saved items at once, so this caches every
//  fetch by itemId+kind instead of re-fetching per row every time the
//  library is opened.
//

import Foundation

struct GingaExtraInfo: Codable, Equatable {
    var author: String?
    var startYear: Int?
    var endYear: Int?
    /// nil when genuinely unknown (a Comic Vine one-shot with nothing
    /// further to check recency against, or a request that failed) —
    /// left blank rather than guessed either way.
    var isOngoing: Bool?

    var yearRangeText: String? {
        guard let startYear else { return nil }
        if let endYear, endYear != startYear { return "\(startYear) - \(endYear)" }
        return "\(startYear)"
    }

    var firstLineText: String? {
        let parts = [author, yearRangeText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var statusLineText: String? {
        guard let isOngoing else { return nil }
        return isOngoing ? "In corso" : "Terminato"
    }
}

@MainActor
final class GingaMetadataCache: ObservableObject {
    static let shared = GingaMetadataCache()

    @Published private(set) var entries: [String: GingaExtraInfo] = [:]
    private var inFlight: Set<String> = []

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("GingaMetadataCache.json")
        fileURL = url
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([String: GingaExtraInfo].self, from: raw) {
            entries = decoded
        }
    }

    func info(itemId: Int, kind: GingaModuleKind) -> GingaExtraInfo? {
        entries[key(itemId: itemId, kind: kind)]
    }

    /// Fetches once per item and caches the result — safe to call from
    /// every row's own `.task`, since a repeat call for an already-cached
    /// (or already in-flight) item is a no-op.
    func load(itemId: Int, kind: GingaModuleKind) async {
        let cacheKey = key(itemId: itemId, kind: kind)
        guard entries[cacheKey] == nil, !inFlight.contains(cacheKey) else { return }
        inFlight.insert(cacheKey)
        defer { inFlight.remove(cacheKey) }

        let info: GingaExtraInfo?
        switch kind {
        case .manga: info = await AniListService.shared.fetchExtraInfo(id: itemId)
        case .comic: info = await ComicVineService.shared.fetchExtraInfo(id: itemId)
        }
        guard let info else { return }
        entries[cacheKey] = info
        save()
    }

    private func key(itemId: Int, kind: GingaModuleKind) -> String {
        "\(kind.rawValue)_\(itemId)"
    }

    private func save() {
        let snapshot = entries
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
