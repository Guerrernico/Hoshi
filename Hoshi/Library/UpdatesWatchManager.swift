//
//  UpdatesWatchManager.swift
//  Hoshi
//
//  Persists the last episode number UpdatesChecker found for each
//  (title, module, catalog entry) it has ever checked, so the next manual
//  check can tell "higher than before" from "same as before" — same plain-
//  JSON-in-Documents pattern as Hoshi/Library/CustomSeasonManager.swift. A
//  movie has no episode number, so its "update" is just presence: found (1)
//  where it previously wasn't (nil/0).
//
//  Keyed by the search result's own href, not just title+module: a module
//  can list a show's later season as a completely separate catalog entry
//  from its own search (same site, different page/href, often not even
//  titled identically — e.g. "Black Clover" vs "Black Clover 2") rather
//  than appending to the first entry's own episode list. UpdatesChecker
//  checks every matching entry it finds, so each needs its own slot here.
//

import Foundation

@MainActor
final class UpdatesWatchManager: ObservableObject {
    static let shared = UpdatesWatchManager()

    /// Keyed `"\(itemId)_\(serviceId.uuidString)_\(href)"`, kept directly
    /// readable/replaceable so BackupManager can snapshot/restore it the
    /// same plain way CustomSeasonManager's allSplits already works.
    @Published private(set) var lastKnownNumbers: [String: Double] = [:]
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("UpdatesWatchState.json")
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([String: Double].self, from: raw) {
            lastKnownNumbers = decoded
        }
    }

    private static func key(itemId: Int, serviceId: UUID, href: String) -> String { "\(itemId)_\(serviceId.uuidString)_\(href)" }

    func lastKnown(itemId: Int, serviceId: UUID, href: String) -> Double? {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId, href: href)]
    }

    func setLastKnown(_ number: Double, itemId: Int, serviceId: UUID, href: String) {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId, href: href)] = number
        save()
    }

    /// Wholesale-replaces every stored number — same semantics as
    /// CustomSeasonManager.restore(_:), used by BackupManager.
    func restore(_ numbers: [String: Double]) {
        lastKnownNumbers = numbers
        save()
    }

    private func save() {
        guard let encoded = try? JSONEncoder().encode(lastKnownNumbers) else { return }
        try? encoded.write(to: fileURL, options: .atomic)
    }
}
