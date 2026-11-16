//
//  UpdatesChecker.swift
//  Hoshi
//
//  The engine behind the manual "controlla aggiornamenti" screen — never
//  runs on its own (no background scheduling, no run-on-launch): only
//  triggered by UpdatesCheckView opening. For every title opted in
//  (LibraryItem.notificationsEnabled) × every module opted in
//  (Service.notificationsEnabled, and still active), re-searches that
//  title on that module exactly the way ModulesSearchResultsSheet already
//  does (JSController.fetchJsSearchResults, then fetchEpisodesJS), and
//  compares the highest episode number found against the last one
//  UpdatesWatchManager remembers for that exact (title, module, catalog
//  entry) triple. A movie has no episode number, so its "update" is just
//  presence: found on a module where the previous check found nothing.
//
//  Checks every matching catalog entry on a module, not just the single
//  best-looking one — some modules list a show's later season as a
//  completely separate entry (see UpdatesWatchManager's header comment),
//  and picking only one match would silently miss it forever. Still
//  deliberately conservative about what counts as a match at all (exact
//  or substring title match only) — a wrong match would risk tracking a
//  completely unrelated title, which is worse than not covering it.
//

import Foundation

struct UpdateResult: Identifiable, Codable {
    let id: UUID
    let item: LibraryItem
    let serviceName: String
    let newNumber: Double
    let isMovie: Bool
    let foundAt: Date

    init(item: LibraryItem, serviceName: String, newNumber: Double, isMovie: Bool) {
        self.id = UUID()
        self.item = item
        self.serviceName = serviceName
        self.newNumber = newNumber
        self.isMovie = isMovie
        self.foundAt = Date()
    }
}

@MainActor
final class UpdatesChecker: ObservableObject {
    static let shared = UpdatesChecker()

    @Published private(set) var isChecking = false
    @Published private(set) var progressText = ""

    private init() {}

    /// Runs one full pass over every opted-in title × opted-in module and
    /// returns whatever looks new. Bounded concurrency (batches of 3) so a
    /// large watch list doesn't fire off dozens of WebView/Cloudflare
    /// resolutions at once.
    func run() async -> [UpdateResult] {
        let items = LibraryManager.shared.notificationEnabledItems()
        let services = ServiceManager.shared.notificationEnabledServices
        guard !items.isEmpty, !services.isEmpty else { return [] }

        isChecking = true
        progressText = ""
        defer { isChecking = false }

        let pairs = items.flatMap { item in services.map { (item, $0) } }
        let batchSize = 3
        var results: [UpdateResult] = []
        var completed = 0

        for batchStart in stride(from: 0, to: pairs.count, by: batchSize) {
            let batch = Array(pairs[batchStart..<min(batchStart + batchSize, pairs.count)])
            await withTaskGroup(of: [UpdateResult].self) { group in
                for (item, service) in batch {
                    group.addTask { await Self.check(item: item, service: service) }
                }
                for await found in group {
                    completed += 1
                    progressText = "Controllo \(completed) di \(pairs.count)…"
                    results.append(contentsOf: found)
                }
            }
        }

        return results
    }

    /// Off the main actor on purpose — the batch above runs several of
    /// these concurrently, same pattern ServiceManager.searchInActiveServices
    /// already uses for its own TaskGroup fan-out.
    nonisolated private static func check(item: LibraryItem, service: Service) async -> [UpdateResult] {
        let jsController = JSController()
        jsController.loadScript(service.jsScript)

        let searchResults: [SearchItem] = await withCheckedContinuation { continuation in
            jsController.fetchJsSearchResults(keyword: item.displayTitle, module: service) { results in
                continuation.resume(returning: results)
            }
        }
        let matches = matchingResults(title: item.displayTitle, in: searchResults)
        guard !matches.isEmpty else { return [] }

        if item.isMovie {
            // Any matching entry counts as "found" for a movie — no
            // per-entry episode tracking needed, just presence.
            let href = matches[0].href
            let previous = await UpdatesWatchManager.shared.lastKnown(itemId: item.id, serviceId: service.id, href: href)
            await UpdatesWatchManager.shared.setLastKnown(1, itemId: item.id, serviceId: service.id, href: href)
            guard let previous, previous == 0 else { return [] }
            return [UpdateResult(item: item, serviceName: service.metadata.sourceName, newNumber: 1, isMovie: true)]
        }

        var found: [UpdateResult] = []
        for match in matches {
            let episodes: [EpisodeLink] = await withCheckedContinuation { continuation in
                jsController.fetchEpisodesJS(url: match.href) { episodes in
                    continuation.resume(returning: episodes)
                }
            }
            guard let maxEpisode = episodes.map(\.number).max() else { continue }
            let maxEpisodeValue = Double(maxEpisode)

            let previous = await UpdatesWatchManager.shared.lastKnown(itemId: item.id, serviceId: service.id, href: match.href)
            await UpdatesWatchManager.shared.setLastKnown(maxEpisodeValue, itemId: item.id, serviceId: service.id, href: match.href)

            guard let previous, maxEpisodeValue > previous else { continue }
            found.append(UpdateResult(item: item, serviceName: service.metadata.sourceName, newNumber: maxEpisodeValue, isMovie: false))
        }
        return found
    }

    /// Every search result whose title either matches `title` exactly or
    /// contains it (in either direction), case-insensitively — not just
    /// the single closest one, so a module that lists a later season as its
    /// own separate entry (rather than appending to the first one's
    /// episode list) still gets picked up.
    nonisolated private static func matchingResults(title: String, in results: [SearchItem]) -> [SearchItem] {
        let normalized = normalize(title)
        guard !normalized.isEmpty else { return [] }
        return results.filter { candidate in
            let candidateNormalized = normalize(candidate.title)
            return candidateNormalized == normalized
                || candidateNormalized.contains(normalized)
                || normalized.contains(candidateNormalized)
        }
    }

    nonisolated private static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
