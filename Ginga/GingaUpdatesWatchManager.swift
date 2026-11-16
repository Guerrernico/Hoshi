//
//  GingaUpdatesWatchManager.swift
//  Hoshi
//
//  Last known chapter number per (title, module) pair — mirrors
//  Hoshi/Library/UpdatesWatchManager.swift for MangaUpdatesChecker instead.
//

import Foundation

@MainActor
final class GingaUpdatesWatchManager: ObservableObject {
    static let shared = GingaUpdatesWatchManager()

    @Published private(set) var lastKnownNumbers: [String: Double] = [:]
    private let fileURL: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("GingaUpdatesWatchState.json")
        guard let raw = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([String: Double].self, from: raw) {
            lastKnownNumbers = decoded
        }
    }

    /// Keyed by the search result's own href too, not just title+module —
    /// see the same note on Hoshi/Library/UpdatesWatchManager.swift: a
    /// module can list a show's later season as a separate catalog entry
    /// entirely.
    private static func key(itemId: Int, serviceId: UUID, href: String) -> String { "\(itemId)_\(serviceId.uuidString)_\(href)" }

    func lastKnown(itemId: Int, serviceId: UUID, href: String) -> Double? {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId, href: href)]
    }

    func setLastKnown(_ number: Double, itemId: Int, serviceId: UUID, href: String) {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId, href: href)] = number
        save()
    }

    func restore(_ numbers: [String: Double]) {
        lastKnownNumbers = numbers
        save()
    }

    private func save() {
        guard let encoded = try? JSONEncoder().encode(lastKnownNumbers) else { return }
        try? encoded.write(to: fileURL, options: .atomic)
    }
}
