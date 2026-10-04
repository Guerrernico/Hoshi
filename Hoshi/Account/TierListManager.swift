//
//  TierListManager.swift
//  Hoshi
//
//  Personal anime tier lists, reached from the Account section
//  (TierListView.swift) - entirely local, not an AniList concept: a title
//  only ends up in a list if the user explicitly adds it from its own
//  MediaDetailView, not every watched title automatically. There are always
//  exactly two lists, each with its own name, tiers and entries, so a title
//  can be filed into either one (or both). Persisted as JSON in the
//  Documents directory, same approach as ProgressManager.
//
//  Every mutation here happens on the main thread from direct user
//  interaction (a tap, a drag-and-drop), not a per-second background tick,
//  so a plain @MainActor class is enough - no concurrent-access plumbing.
//

import Foundation
import SwiftUI
import UIKit

/// One row of a tier list (S/A/B/... by default, but freely
/// renameable/recolorable/addable/removable).
struct TierListTier: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var colorRed: Double
    var colorGreen: Double
    var colorBlue: Double

    var color: Color { Color(red: colorRed, green: colorGreen, blue: colorBlue) }
}

extension TierListTier {
    /// Black or white, whichever reads better on this tier's color (WCAG
    /// contrast ratio against the sRGB relative luminance).
    var labelTextColor: Color {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(colorRed) + 0.7152 * linear(colorGreen) + 0.0722 * linear(colorBlue)
        let contrastWithBlack = (luminance + 0.05) / 0.05
        let contrastWithWhite = 1.05 / (luminance + 0.05)
        return contrastWithBlack >= contrastWithWhite ? .black.opacity(0.85) : .white
    }

    init(name: String, color: Color) {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(id: UUID(), name: name, colorRed: Double(r), colorGreen: Double(g), colorBlue: Double(b))
    }

    static func makeDefaults() -> [TierListTier] {
        [
            TierListTier(id: UUID(), name: "S", colorRed: 1.00, colorGreen: 0.42, colorBlue: 0.42),
            TierListTier(id: UUID(), name: "A", colorRed: 1.00, colorGreen: 0.69, colorBlue: 0.35),
            TierListTier(id: UUID(), name: "B", colorRed: 1.00, colorGreen: 0.88, colorBlue: 0.40),
            TierListTier(id: UUID(), name: "C", colorRed: 0.70, colorGreen: 0.95, colorBlue: 0.73),
            TierListTier(id: UUID(), name: "D", colorRed: 0.45, colorGreen: 0.75, colorBlue: 0.99)
        ]
    }
}

/// One title placed in (or waiting to be placed in) a tier list.
/// `tierId == nil` means it's sitting in that list's unranked tray.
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

struct TierList: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var tiers: [TierListTier]
    var entries: [TierListEntry]

    init(id: UUID = UUID(), name: String, tiers: [TierListTier] = TierListTier.makeDefaults(), entries: [TierListEntry] = []) {
        self.id = id
        self.name = name
        self.tiers = tiers
        self.entries = entries
    }
}

struct TierListStore: Codable {
    var lists: [TierList]

    static func makeDefault() -> TierListStore {
        TierListStore(lists: [TierList(name: "Tier List 1"), TierList(name: "Tier List 2")])
    }
}

/// The single-list format from before there were two lists — read once so an
/// existing tier list isn't lost on the first launch after that change.
private struct LegacyTierListData: Codable {
    var tiers: [TierListTier]
    var entries: [TierListEntry]
}

@MainActor
final class TierListManager: ObservableObject {
    static let shared = TierListManager()

    @Published private(set) var store: TierListStore

    private let fileManager = FileManager.default
    private let fileURL: URL
    private let legacyFileURL: URL

    private init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = documents.appendingPathComponent("TierListStore.json")
        legacyFileURL = documents.appendingPathComponent("TierListData.json")
        store = Self.loadStore(from: fileURL, legacyURL: legacyFileURL)
    }

    var lists: [TierList] { store.lists }

    func list(id: UUID) -> TierList? {
        store.lists.first { $0.id == id }
    }

    // MARK: - Persistence

    private static func loadStore(from url: URL, legacyURL: URL) -> TierListStore {
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(TierListStore.self, from: raw) {
            return decoded
        }
        if let raw = try? Data(contentsOf: legacyURL), let legacy = try? JSONDecoder().decode(LegacyTierListData.self, from: raw) {
            var migrated = TierListStore.makeDefault()
            migrated.lists[0].tiers = legacy.tiers
            migrated.lists[0].entries = legacy.entries
            return migrated
        }
        return TierListStore.makeDefault()
    }

    private func save() {
        guard let raw = try? JSONEncoder().encode(store) else { return }
        try? raw.write(to: fileURL, options: .atomic)
    }

    /// Wholesale-replaces both lists — used only by the backup feature's
    /// restore path (see Hoshi/Backup/BackupManager.swift).
    func restore(_ newStore: TierListStore) {
        store = newStore.lists.isEmpty ? TierListStore.makeDefault() : newStore
        save()
    }

    private func mutate(_ listId: UUID, _ change: (inout TierList) -> Void) {
        guard let index = store.lists.firstIndex(where: { $0.id == listId }) else { return }
        change(&store.lists[index])
        save()
    }

    // MARK: - Entries

    func isInAnyList(mediaId: Int, isMovie: Bool) -> Bool {
        store.lists.contains { list in
            list.entries.contains { $0.mediaId == mediaId && $0.isMovie == isMovie }
        }
    }

    func isInList(_ listId: UUID, mediaId: Int, isMovie: Bool) -> Bool {
        list(id: listId)?.entries.contains { $0.mediaId == mediaId && $0.isMovie == isMovie } ?? false
    }

    /// Adds the title to `listId`'s unranked tray, or removes it from that
    /// list if it's already there. Returns whether it's now in the list.
    @discardableResult
    func toggle(mediaId: Int, title: String, posterPath: String?, isMovie: Bool, inList listId: UUID) -> Bool {
        var nowIn = false
        mutate(listId) { list in
            if let index = list.entries.firstIndex(where: { $0.mediaId == mediaId && $0.isMovie == isMovie }) {
                list.entries.remove(at: index)
            } else {
                list.entries.append(TierListEntry(mediaId: mediaId, title: title, posterPath: posterPath, isMovie: isMovie, tierId: nil))
                nowIn = true
            }
        }
        return nowIn
    }

    func removeEntry(id: String, inList listId: UUID) {
        mutate(listId) { list in
            list.entries.removeAll { $0.id == id }
        }
    }

    /// Moves an entry into `tierId` (nil sends it back to the unranked tray).
    /// Inserted right before `targetId` if given, otherwise after the last
    /// entry already in that tier. A list's entries array order is what each
    /// tier's display order is derived from, so this is also how reordering
    /// within a tier works.
    func moveEntry(id: String, toTier tierId: UUID?, before targetId: String? = nil, inList listId: UUID) {
        mutate(listId) { list in
            guard targetId != id, let sourceIndex = list.entries.firstIndex(where: { $0.id == id }) else { return }
            var entry = list.entries.remove(at: sourceIndex)
            entry.tierId = tierId

            if let targetId, let targetIndex = list.entries.firstIndex(where: { $0.id == targetId }) {
                list.entries.insert(entry, at: targetIndex)
            } else if let lastIndex = list.entries.lastIndex(where: { $0.tierId == tierId }) {
                list.entries.insert(entry, at: lastIndex + 1)
            } else {
                list.entries.append(entry)
            }
        }
    }

    func entries(inTier tierId: UUID?, list listId: UUID) -> [TierListEntry] {
        list(id: listId)?.entries.filter { $0.tierId == tierId } ?? []
    }

    // MARK: - Tiers

    func addTier(name: String, color: Color, listId: UUID) {
        mutate(listId) { list in
            list.tiers.append(TierListTier(name: name, color: color))
        }
    }

    func updateTier(_ tier: TierListTier, listId: UUID) {
        mutate(listId) { list in
            guard let index = list.tiers.firstIndex(where: { $0.id == tier.id }) else { return }
            list.tiers[index] = tier
        }
    }

    /// Entries that were in the removed tier fall back to that list's
    /// unranked tray rather than being deleted with it.
    func removeTier(id: UUID, listId: UUID) {
        mutate(listId) { list in
            list.tiers.removeAll { $0.id == id }
            for index in list.entries.indices where list.entries[index].tierId == id {
                list.entries[index].tierId = nil
            }
        }
    }

    func moveTiers(fromOffsets source: IndexSet, toOffset destination: Int, listId: UUID) {
        mutate(listId) { list in
            list.tiers.move(fromOffsets: source, toOffset: destination)
        }
    }

    // MARK: - Lists

    /// Ignores a blank name rather than storing one — the list would be
    /// unselectable as a segment otherwise.
    func renameList(_ listId: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutate(listId) { list in
            list.name = trimmed
        }
    }
}
