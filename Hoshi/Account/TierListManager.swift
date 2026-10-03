//
//  TierListManager.swift
//  Hoshi
//
//  A personal anime tier list, reached from the Account section
//  (TierListView.swift) - entirely local, not an AniList concept: a title
//  only ends up here if the user explicitly adds it from its own
//  MediaDetailView ("Aggiungi alla Tier List" button), not every watched
//  title automatically. Persisted as JSON in the Documents directory, same
//  approach as ProgressManager.
//
//  Unlike ProgressManager's accessQueue, every mutation here happens on the
//  main thread from direct user interaction (a tap, a drag-and-drop) rather
//  than a per-second background tick, so a plain @MainActor class is enough
//  - no concurrent-access plumbing needed.
//

import Foundation
import SwiftUI
import UIKit

/// One row of the tier list (S/A/B/... by default, but freely
/// renameable/recolorable/addable/removable - "Personalizzabili" per the
/// user's own choice).
struct TierListTier: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var colorRed: Double
    var colorGreen: Double
    var colorBlue: Double

    var color: Color { Color(red: colorRed, green: colorGreen, blue: colorBlue) }
}

extension TierListTier {
    init(name: String, color: Color) {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(id: UUID(), name: name, colorRed: Double(r), colorGreen: Double(g), colorBlue: Double(b))
    }

    static let defaults: [TierListTier] = [
        TierListTier(id: UUID(), name: "S", colorRed: 1.00, colorGreen: 0.42, colorBlue: 0.42),
        TierListTier(id: UUID(), name: "A", colorRed: 1.00, colorGreen: 0.69, colorBlue: 0.35),
        TierListTier(id: UUID(), name: "B", colorRed: 1.00, colorGreen: 0.88, colorBlue: 0.40),
        TierListTier(id: UUID(), name: "C", colorRed: 0.70, colorGreen: 0.95, colorBlue: 0.73),
        TierListTier(id: UUID(), name: "D", colorRed: 0.45, colorGreen: 0.75, colorBlue: 0.99)
    ]
}

/// One title placed in (or waiting to be placed in) the tier list.
/// `tierId == nil` means it's sitting in the unranked tray, added but not
/// yet dragged into a tier.
struct TierListEntry: Codable, Identifiable, Equatable {
    let mediaId: Int
    let title: String
    let posterPath: String?
    let isMovie: Bool
    var tierId: UUID?

    var id: String { "\(isMovie ? "movie" : "tv")_\(mediaId)" }

    var fullPosterURL: URL? {
        guard let posterPath else { return nil }
        return URL(string: "\(TMDBService.posterImageBaseURL)\(posterPath)")
    }
}

struct TierListData: Codable {
    var tiers: [TierListTier] = TierListTier.defaults
    var entries: [TierListEntry] = []
}

@MainActor
final class TierListManager: ObservableObject {
    static let shared = TierListManager()

    @Published private(set) var data = TierListData()

    private let fileManager = FileManager.default
    private let fileURL: URL

    private init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("TierListData.json")
        load()
    }

    // MARK: - Persistence

    private func load() {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        do {
            let raw = try Data(contentsOf: fileURL)
            data = try JSONDecoder().decode(TierListData.self, from: raw)
        } catch {
            Logger.shared.log("Failed to load tier list data: \(error.localizedDescription)", type: "Error")
        }
    }

    private func save() {
        do {
            let raw = try JSONEncoder().encode(data)
            try raw.write(to: fileURL, options: .atomic)
        } catch {
            Logger.shared.log("Failed to save tier list data: \(error.localizedDescription)", type: "Error")
        }
    }

    // MARK: - Entries

    func isInTierList(mediaId: Int, isMovie: Bool) -> Bool {
        data.entries.contains { $0.mediaId == mediaId && $0.isMovie == isMovie }
    }

    /// Adds `mediaId` to the unranked tray, or removes it entirely if it's
    /// already in the list (MediaDetailView's button toggles). Returns the
    /// new membership state.
    @discardableResult
    func toggle(mediaId: Int, title: String, posterPath: String?, isMovie: Bool) -> Bool {
        if let index = data.entries.firstIndex(where: { $0.mediaId == mediaId && $0.isMovie == isMovie }) {
            data.entries.remove(at: index)
            save()
            return false
        }
        data.entries.append(TierListEntry(mediaId: mediaId, title: title, posterPath: posterPath, isMovie: isMovie, tierId: nil))
        save()
        return true
    }

    func removeEntry(id: String) {
        data.entries.removeAll { $0.id == id }
        save()
    }

    /// Moves an entry into `tierId` (nil sends it back to the unranked
    /// tray). Inserted right before `targetId` if given, otherwise after the
    /// last entry already in that tier. The global `entries` array order is
    /// what each tier's display order is derived from, so this is also how
    /// reordering within a tier works.
    func moveEntry(id: String, toTier tierId: UUID?, before targetId: String? = nil) {
        guard targetId != id, let sourceIndex = data.entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = data.entries.remove(at: sourceIndex)
        entry.tierId = tierId

        if let targetId, let targetIndex = data.entries.firstIndex(where: { $0.id == targetId }) {
            data.entries.insert(entry, at: targetIndex)
        } else if let lastIndex = data.entries.lastIndex(where: { $0.tierId == tierId }) {
            data.entries.insert(entry, at: lastIndex + 1)
        } else {
            data.entries.append(entry)
        }
        save()
    }

    func entries(inTier tierId: UUID?) -> [TierListEntry] {
        data.entries.filter { $0.tierId == tierId }
    }

    // MARK: - Tiers

    func addTier(name: String, color: Color) {
        data.tiers.append(TierListTier(name: name, color: color))
        save()
    }

    func updateTier(_ tier: TierListTier) {
        guard let index = data.tiers.firstIndex(where: { $0.id == tier.id }) else { return }
        data.tiers[index] = tier
        save()
    }

    /// Entries that were in the removed tier fall back to the unranked tray
    /// rather than being deleted with it.
    func removeTier(id: UUID) {
        data.tiers.removeAll { $0.id == id }
        for index in data.entries.indices where data.entries[index].tierId == id {
            data.entries[index].tierId = nil
        }
        save()
    }

    func moveTiers(fromOffsets source: IndexSet, toOffset destination: Int) {
        data.tiers.move(fromOffsets: source, toOffset: destination)
        save()
    }
}
