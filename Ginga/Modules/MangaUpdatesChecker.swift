//
//  MangaUpdatesChecker.swift
//  Hoshi
//
//  Manga/comics mirror of Hoshi/Modules/UpdatesChecker.swift — same manual,
//  on-demand-only design, just against GingaLibraryItem/MangaService and
//  chapters instead of episodes. Manga and comics are checked separately
//  (never a manga title against a comic module or vice versa), same split
//  MangaServiceManager.activeServices(kind:) already enforces everywhere
//  else. Checks every matching catalog entry on a module, not just one —
//  see the header comment on UpdatesChecker.swift for why.
//

import Foundation

struct MangaUpdateResult: Identifiable, Codable {
    let id: UUID
    let item: GingaLibraryItem
    let kind: GingaModuleKind
    let serviceName: String
    let newChapter: Double
    let foundAt: Date

    init(item: GingaLibraryItem, kind: GingaModuleKind, serviceName: String, newChapter: Double) {
        self.id = UUID()
        self.item = item
        self.kind = kind
        self.serviceName = serviceName
        self.newChapter = newChapter
        self.foundAt = Date()
    }
}

@MainActor
final class MangaUpdatesChecker: ObservableObject {
    static let shared = MangaUpdatesChecker()

    @Published private(set) var isChecking = false
    @Published private(set) var progressText = ""

    private init() {}

    func run() async -> [MangaUpdateResult] {
        let pairs = Self.pairs(kind: .manga) + Self.pairs(kind: .comic)
        guard !pairs.isEmpty else { return [] }

        isChecking = true
        progressText = ""
        defer { isChecking = false }

        let batchSize = 3
        var results: [MangaUpdateResult] = []
        var completed = 0

        for batchStart in stride(from: 0, to: pairs.count, by: batchSize) {
            let batch = Array(pairs[batchStart..<min(batchStart + batchSize, pairs.count)])
            await withTaskGroup(of: [MangaUpdateResult].self) { group in
                for (item, kind, service) in batch {
                    group.addTask { await Self.check(item: item, kind: kind, service: service) }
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

    private static func pairs(kind: GingaModuleKind) -> [(GingaLibraryItem, GingaModuleKind, MangaService)] {
        let items = GingaLibraryManager.shared.notificationEnabledItems(kind: kind)
        let services = MangaServiceManager.shared.notificationEnabledServices.filter { $0.metadata.moduleKind == kind }
        guard !items.isEmpty, !services.isEmpty else { return [] }
        return items.flatMap { item in services.map { (item, kind, $0) } }
    }

    nonisolated private static func check(item: GingaLibraryItem, kind: GingaModuleKind, service: MangaService) async -> [MangaUpdateResult] {
        let controller = MangaJSController()
        controller.loadScript(service.jsScript)

        let searchResults: [MangaSearchItem] = await withCheckedContinuation { continuation in
            controller.fetchSearchResults(keyword: item.title) { results in
                continuation.resume(returning: results)
            }
        }
        let matches = matchingResults(title: item.title, in: searchResults)
        guard !matches.isEmpty else { return [] }

        var found: [MangaUpdateResult] = []
        for match in matches {
            let chapters: [MangaChapterLink] = await withCheckedContinuation { continuation in
                controller.fetchChapters(url: match.href) { chapters in
                    continuation.resume(returning: chapters)
                }
            }
            guard let maxChapter = chapters.map(\.number).max() else { continue }

            let previous = await GingaUpdatesWatchManager.shared.lastKnown(itemId: item.id, serviceId: service.id, href: match.href)
            await GingaUpdatesWatchManager.shared.setLastKnown(maxChapter, itemId: item.id, serviceId: service.id, href: match.href)

            guard let previous, maxChapter > previous else { continue }
            found.append(MangaUpdateResult(item: item, kind: kind, serviceName: service.metadata.sourceName, newChapter: maxChapter))
        }
        return found
    }

    nonisolated private static func matchingResults(title: String, in results: [MangaSearchItem]) -> [MangaSearchItem] {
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
