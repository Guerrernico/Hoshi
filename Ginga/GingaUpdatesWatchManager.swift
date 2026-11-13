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

    private static func key(itemId: Int, serviceId: UUID) -> String { "\(itemId)_\(serviceId.uuidString)" }

    func lastKnown(itemId: Int, serviceId: UUID) -> Double? {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId)]
    }

    func setLastKnown(_ number: Double, itemId: Int, serviceId: UUID) {
        lastKnownNumbers[Self.key(itemId: itemId, serviceId: serviceId)] = number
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
