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
//  does (JSController.fetchJsSearchResults, then fetchEpisodesJS on the
//  best match), and compares the highest episode number found against the
//  last one UpdatesWatchManager remembers for that exact (title, module)
//  pair. A movie has no episode number, so its "update" is just presence:
//  found on a module where the previous check found nothing.
//
//  Deliberately conservative about matching: only a case-insensitive exact
//  or substring title match counts, otherwise that module is silently
//  skipped for that title — a wrong match would risk tracking (and
//  reporting updates for) a completely different title by mistake, which is
//  worse than just not covering it.
//

import Foundation

struct UpdateResult: Identifiable {
    let id = UUID()
    let item: LibraryItem
    let serviceName: String
    let newNumber: Double
    let isMovie: Bool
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
            await withTaskGroup(of: UpdateResult?.self) { group in
                for (item, service) in batch {
                    group.addTask { await Self.check(item: item, service: service) }
                }
                for await result in group {
                    completed += 1
                    progressText = "Controllo \(completed) di \(pairs.count)…"
                    if let result { results.append(result) }
                }
            }
        }

        return results
    }

    /// Off the main actor on purpose — the batch above runs several of
    /// these concurrently, same pattern ServiceManager.searchInActiveServices
    /// already uses for its own TaskGroup fan-out.
    nonisolated private static func check(item: LibraryItem, service: Service) async -> UpdateResult? {
        let jsController = JSController()
        jsController.loadScript(service.jsScript)

        let searchResults: [SearchItem] = await withCheckedContinuation { continuation in
            jsController.fetchJsSearchResults(keyword: item.displayTitle, module: service) { results in
                continuation.resume(returning: results)
            }
        }
        let match = bestMatch(title: item.displayTitle, in: searchResults)

        if item.isMovie {
            let previous = await UpdatesWatchManager.shared.lastKnown(itemId: item.id, serviceId: service.id)
            let foundNow: Double = match != nil ? 1 : 0
            await UpdatesWatchManager.shared.setLastKnown(foundNow, itemId: item.id, serviceId: service.id)
            guard let previous, previous == 0, foundNow == 1 else { return nil }
            return UpdateResult(item: item, serviceName: service.metadata.sourceName, newNumber: 1, isMovie: true)
        }

        guard let match else { return nil }

        let episodes: [EpisodeLink] = await withCheckedContinuation { continuation in
            jsController.fetchEpisodesJS(url: match.href) { episodes in
                continuation.resume(returning: episodes)
            }
        }
        guard let maxEpisode = episodes.map(\.number).max() else { return nil }
        let maxEpisodeValue = Double(maxEpisode)

        let previous = await UpdatesWatchManager.shared.lastKnown(itemId: item.id, serviceId: service.id)
        await UpdatesWatchManager.shared.setLastKnown(maxEpisodeValue, itemId: item.id, serviceId: service.id)

        guard let previous, maxEpisodeValue > previous else { return nil }
        return UpdateResult(item: item, serviceName: service.metadata.sourceName, newNumber: maxEpisodeValue, isMovie: false)
    }

    nonisolated private static func bestMatch(title: String, in results: [SearchItem]) -> SearchItem? {
        let normalized = normalize(title)
        guard !normalized.isEmpty else { return nil }
        if let exact = results.first(where: { normalize($0.title) == normalized }) { return exact }
        return results.first { candidate in
            let candidateNormalized = normalize(candidate.title)
            return candidateNormalized.contains(normalized) || normalized.contains(candidateNormalized)
        }
    }

    nonisolated private static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
