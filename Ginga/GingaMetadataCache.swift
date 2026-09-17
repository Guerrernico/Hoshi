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
    /// AniList's own `genres` for manga; Comic Vine has no genre concept
    /// at all for a volume, so its closest equivalent — the volume's most
    /// prominent characters — is used instead (see ComicVineService).
    /// Optional (not just possibly-empty) so an old cached entry from
    /// before this field existed decodes as "not fetched" rather than
    /// "fetched, found none".
    var tags: [String]?
    /// Already HTML-stripped (see String.strippingGingaHTML below) —
    /// both AniList's and Comic Vine's own description fields come back
    /// with raw `<br>`/`<p>` tags in them either way.
    var synopsis: String?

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

    var tagsLineText: String? {
        guard let tags, !tags.isEmpty else { return nil }
        return tags.joined(separator: ", ")
    }
}

extension String {
    /// Best-effort HTML → plain text for AniList's/Comic Vine's own
    /// description fields, both simple enough (`<br>`, `<p>`, the odd
    /// `<i>`/`<a>`) that a real HTML parser (NSAttributedString's own HTML
    /// document type needs the main thread, which an async network
    /// fetch's continuation isn't guaranteed to be on) would be overkill.
    var strippingGingaHTML: String {
        var result = self
        result = result.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "</p>", with: "\n\n", options: .regularExpression, range: nil)
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        // AniList's own spoiler-hiding markup — shown plainly rather than
        // building a real disclosure control just for a synopsis line.
        result = result.replacingOccurrences(of: "~!", with: "")
        result = result.replacingOccurrences(of: "!~", with: "")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        result = result.replacingOccurrences(of: "&quot;", with: "\"")
        result = result.replacingOccurrences(of: "&#039;", with: "'")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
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
        // Bumped to V2 when tags/synopsis were added: `load()` only ever
        // fetches for an itemId+kind it has no cache entry for at all, so
        // an item already viewed under the old shape (author/year/status
        // only) would otherwise keep silently reporting "no tags, no
        // synopsis" forever instead of ever picking the new fields up —
        // exactly what made both look entirely broken after being added.
        // Renaming forces one clean re-fetch per title instead.
        let url = Self.documentsDirectory.appendingPathComponent("GingaMetadataCacheV2.json")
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
