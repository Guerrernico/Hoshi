//
//  LibrarySorting.swift
//  Hoshi
//
//  Sort options for a library folder's contents — the "Alfabetico" ordering
//  logic is adapted from LunaNew's own CollectionDetailView.SortOption; the
//  other three (byAdded/byRating/byReleaseDate) follow the same shape.
//
//  Subfolders are never a separate group: they're pooled into the very same
//  list as the folder's items and take part in every sort using the values
//  described below, so a folder full of both reads as one ordered list.
//

import Foundation

enum LibrarySortOption: String, CaseIterable, Hashable {
    case alphabetical
    case alphabeticalDesc
    case byAdded
    case byAddedDesc
    case byRating
    case byRatingDesc
    case byReleaseDate
    case byReleaseDateDesc
    case byLastWatched

    var label: String {
        switch self {
        case .alphabetical: return "Alfabetico (A-Z)"
        case .alphabeticalDesc: return "Alfabetico (Z-A)"
        case .byAdded: return "Data di Aggiunta (meno recenti prima)"
        case .byAddedDesc: return "Data di Aggiunta (più recenti prima)"
        case .byRating: return "Valutazione (crescente)"
        case .byRatingDesc: return "Valutazione (decrescente)"
        case .byReleaseDate: return "Data di Uscita (meno recenti prima)"
        case .byReleaseDateDesc: return "Data di Uscita (più recenti prima)"
        case .byLastWatched: return "Ultimo guardato"
        }
    }

    var systemImage: String {
        switch self {
        case .alphabetical, .alphabeticalDesc: return "textformat.abc"
        case .byAdded, .byAddedDesc: return "calendar.badge.plus"
        case .byRating, .byRatingDesc: return "star"
        case .byReleaseDate, .byReleaseDateDesc: return "calendar"
        case .byLastWatched: return "clock.arrow.circlepath"
        }
    }
}

/// One row in a folder's list view — either one of its saved titles or one
/// of its subfolders, pooled together so they can be sorted as a single list.
enum LibraryFolderDisplayEntry: Identifiable {
    case item(LibraryItem)
    case subfolder(LibraryFolder)

    var id: String {
        switch self {
        case .item(let item): return "item_\(item.id)"
        case .subfolder(let folder): return "sub_\(folder.id.uuidString)"
        }
    }

    var displayName: String {
        switch self {
        case .item(let item): return item.displayTitle
        case .subfolder(let folder): return folder.name
        }
    }

    var dateAdded: Date {
        switch self {
        case .item(let item): return item.dateAdded
        case .subfolder(let folder): return folder.dateAdded
        }
    }

    /// A subfolder has no rating of its own — 0 sorts it alongside/below
    /// unrated items rather than arbitrarily first or last.
    var voteAverage: Double {
        switch self {
        case .item(let item): return item.voteAverage ?? 0
        case .subfolder: return 0
        }
    }

    /// A subfolder has no release date — an empty string sorts before any
    /// real date in ascending order, same reasoning as `voteAverage`.
    var releaseDate: String {
        switch self {
        case .item(let item): return item.releaseDate ?? ""
        case .subfolder: return ""
        }
    }

    /// `.distantPast` for anything never watched, so it naturally sorts to
    /// the back of "Ultimo guardato" rather than before real dates. A
    /// subfolder has no watch history of its own — it takes the most
    /// recent watch date among the titles directly inside it, the same
    /// "pool the contents" idea `LibraryFolder.allItems` uses elsewhere.
    var lastWatched: Date {
        switch self {
        case .item(let item):
            return ProgressManager.shared.lastWatchedDate(tmdbId: item.id, isMovie: item.isMovie) ?? .distantPast
        case .subfolder(let folder):
            return folder.allItems
                .compactMap { ProgressManager.shared.lastWatchedDate(tmdbId: $0.id, isMovie: $0.isMovie) }
                .max() ?? .distantPast
        }
    }
}

enum LibrarySorter {
    static func sort(items: [LibraryItem], subfolders: [LibraryFolder], by option: LibrarySortOption) -> [LibraryFolderDisplayEntry] {
        let entries: [LibraryFolderDisplayEntry] = items.map { .item($0) } + subfolders.map { .subfolder($0) }

        switch option {
        case .alphabetical:
            return sortAlphabetically(entries, descending: false)
        case .alphabeticalDesc:
            return sortAlphabetically(entries, descending: true)
        case .byAdded:
            return entries.sorted { $0.dateAdded < $1.dateAdded }
        case .byAddedDesc:
            return entries.sorted { $0.dateAdded > $1.dateAdded }
        case .byRating:
            return entries.sorted { $0.voteAverage < $1.voteAverage }
        case .byRatingDesc:
            return entries.sorted { $0.voteAverage > $1.voteAverage }
        case .byReleaseDate:
            return entries.sorted { $0.releaseDate < $1.releaseDate }
        case .byReleaseDateDesc:
            return entries.sorted { $0.releaseDate > $1.releaseDate }
        case .byLastWatched:
            return entries.sorted { $0.lastWatched > $1.lastWatched }
        }
    }

    // MARK: - Alphabetical

    /// A leading symbol run stripped off, so sorting starts at the first
    /// actual letter/digit — "★Attack on Titan" sorts as "Attack on Titan".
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

    /// Titles starting with a number always sort before titles starting with
    /// a letter, in *either* direction — only each group's own internal
    /// order (numeric low-to-high vs high-to-low, text A-Z vs Z-A) flips
    /// with `descending`. A whole-array reverse would instead put letters
    /// before numbers once descending, which isn't what was asked for.
    private static func sortAlphabetically(_ entries: [LibraryFolderDisplayEntry], descending: Bool) -> [LibraryFolderDisplayEntry] {
        var numberGroup: [(entry: LibraryFolderDisplayEntry, value: Int)] = []
        var textGroup: [(entry: LibraryFolderDisplayEntry, value: String)] = []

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
