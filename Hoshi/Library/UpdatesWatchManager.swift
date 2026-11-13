//
//  UpdatesWatchManager.swift
//  Hoshi
//
//  Persists the last episode number UpdatesChecker found for each
//  (title, module) pair it has ever checked, so the next manual check can
//  tell "higher than before" from "same as before" — same plain-JSON-in-
//  Documents pattern as Hoshi/Library/CustomSeasonManager.swift. A movie
//  has no episode number, so its "update" is just presence: found (1) where
//  it previously wasn't (nil/0).
//

import Foundation

@MainActor
final class UpdatesWatchManager: ObservableObject {
    static let shared = UpdatesWatchManager()

    /// Keyed `"\(itemId)_\(serviceId.uuidString)"`, kept directly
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

    private static func key(itemId: Int, serviceId: UUID) -> String { "\(itemId)_\(serviceId.uuidString)" }

    func lastKnown(itemId: Int, serviceId: UUID) -> Double? {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId)]
    }

    func setLastKnown(_ number: Double, itemId: Int, serviceId: UUID) {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId)] = number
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
