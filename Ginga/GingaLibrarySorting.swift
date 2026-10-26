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
}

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
        // GingaReadProgressManager only keeps *which* chapters were read
        // (deliberately, per its own header comment), not *when* — there's
        // no date to sort by here the way the video side's
        // ProgressManager.lastWatchedDate has, so this falls back to a
        // no-op same as byRating/byReleaseDate above rather than reusing
        // the sort menu's "Ultimo guardato" label on manga/comics for
        // something it can't actually do yet.
        case .byLastWatched:
            return entries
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
