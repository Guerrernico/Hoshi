//
//  GingaLibrarySorting.swift
//  Hoshi
//
//  Pools a folder's (or a whole library's) items and subfolders into one
//  sorted list — same idea as Hoshi/Library/LibrarySorting.swift, for
//  GingaLibraryItem/GingaLibraryFolder instead. Reuses LibrarySortOption
//  itself directly (it's just a case set, not tied to LibraryItem/Folder).
//  GingaLibraryItem has no rating or release date of its own (unlike the
//  TMDB-backed LibraryItem), so byRating/byReleaseDate fall back to treating
//  every entry as equal — kept rather than removed so the same sort menu
//  works here without a special case in the UI, even though those two
//  options don't do much yet.
//

import Foundation

// @MainActor because `lastRead` below reads GingaReadProgressManager.shared,
// which is itself @MainActor — every call site is a SwiftUI View's computed
// property anyway (MainActor-isolated already via View's own requirement),
// so this doesn't constrain anything that wasn't already true in practice.
@MainActor
enum GingaLibraryDisplayEntry: Identifiable {
    case item(GingaLibraryItem)
    case subfolder(GingaLibraryFolder)

    var id: String {
        switch self {
        case .item(let item): return "item_\(item.id)"
        case .subfolder(let folder): return "sub_\(folder.id.uuidString)"
        }
    }

    var displayName: String {
        switch self {
        case .item(let item): return item.title
        case .subfolder(let folder): return folder.name
        }
    }

    var dateAdded: Date {
        switch self {
        case .item(let item): return item.dateAdded
        case .subfolder(let folder): return folder.dateAdded
        }
    }

    /// `.distantPast` for anything never read, same reasoning as the video
    /// side's LibraryFolderDisplayEntry.lastWatched — a subfolder pools the
    /// most recent read date among the items directly inside it.
    var lastRead: Date {
        switch self {
        case .item(let item):
            return GingaReadProgressManager.shared.lastReadDate(itemId: item.id) ?? .distantPast
        case .subfolder(let folder):
            return folder.allItems
                .compactMap { GingaReadProgressManager.shared.lastReadDate(itemId: $0.id) }
                .max() ?? .distantPast
        }
    }
}

@MainActor
enum GingaLibrarySorter {
    static func sort(items: [GingaLibraryItem], subfolders: [GingaLibraryFolder], by option: LibrarySortOption) -> [GingaLibraryDisplayEntry] {
        let entries: [GingaLibraryDisplayEntry] = items.map { .item($0) } + subfolders.map { .subfolder($0) }

        switch option {
        case .alphabetical:
            return sortAlphabetically(entries, descending: false)
        case .alphabeticalDesc:
            return sortAlphabetically(entries, descending: true)
        case .byAdded:
            return entries.sorted { $0.dateAdded < $1.dateAdded }
        case .byAddedDesc:
            return entries.sorted { $0.dateAdded > $1.dateAdded }
        case .byRating, .byRatingDesc, .byReleaseDate, .byReleaseDateDesc:
            return entries
        case .byLastWatched:
            return entries.sorted { $0.lastRead > $1.lastRead }
        }
    }

    private static func trimmedLeading(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            if ch.isLetter || ch.isNumber { return String(trimmed[idx...]) }
            idx = trimmed.index(after: idx)
        }
        return trimmed
    }

    private enum LeadingCharacterKind {
        case number(Int)
        case text(String)
    }

    private static func leadingKind(of s: String) -> LeadingCharacterKind {
        let t = trimmedLeading(s)
        guard let first = t.first else { return .text(s.lowercased()) }
        if first.isNumber {
            var numStr = ""
            for ch in t {
                if ch.isNumber { numStr.append(ch) } else { break }
            }
            return .number(Int(numStr) ?? 0)
        }
        return .text(t.lowercased())
    }

    private static func sortAlphabetically(_ entries: [GingaLibraryDisplayEntry], descending: Bool) -> [GingaLibraryDisplayEntry] {
        var numberGroup: [(entry: GingaLibraryDisplayEntry, value: Int)] = []
        var textGroup: [(entry: GingaLibraryDisplayEntry, value: String)] = []

        for entry in entries {
            switch leadingKind(of: entry.displayName) {
            case .number(let n): numberGroup.append((entry, n))
            case .text(let t): textGroup.append((entry, t))
            }
        }

        let sortedNumbers = numberGroup.sorted { a, b in
            if a.value == b.value {
                let cmp = a.entry.displayName.localizedCaseInsensitiveCompare(b.entry.displayName)
                return descending ? cmp == .orderedDescending : cmp == .orderedAscending
            }
            return descending ? a.value > b.value : a.value < b.value
        }.map { $0.entry }

        let sortedTexts = textGroup.sorted { a, b in
            let cmp = a.value.localizedCaseInsensitiveCompare(b.value)
            if cmp == .orderedSame {
                let full = a.entry.displayName.localizedCaseInsensitiveCompare(b.entry.displayName)
                return descending ? full == .orderedDescending : full == .orderedAscending
            }
            return descending ? cmp == .orderedDescending : cmp == .orderedAscending
        }.map { $0.entry }

        return sortedNumbers + sortedTexts
    }
}
