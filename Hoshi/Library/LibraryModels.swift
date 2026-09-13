//
//  LibraryModels.swift
//  Hoshi
//
//  Adapted from LunaNew's Models/Library/{LibraryItem,LibraryCollection}.swift
//  — trimmed to plain value types (no ObservableObject-per-folder nesting)
//  to match how Hoshi's own ProgressManager models its data. Folders are
//  fully separate per library (an Anime folder never shows up in Film e
//  Serie TV and vice versa), matching the two-tab split Hoshi already has.
//

import Foundation

/// One saved title. Deliberately its own small struct rather than embedding
/// `MediaCardItem` (which isn't `Codable`) — only what's needed to show a
/// poster and reopen `MediaDetailView` is kept; everything else is re-fetched
/// from TMDB by id, same as `ContinueWatchingRow` already does.
struct LibraryItem: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let posterPath: String?
    let isMovie: Bool
    var dateAdded: Date = Date()
    /// Captured at save time from the detail screen's own freshly-fetched
    /// TMDB data — used only for sorting/display in a folder's list view,
    /// never re-fetched. `releaseDate` is TMDB's raw "YYYY-MM-DD" (or just
    /// "YYYY") string, which sorts correctly as plain text.
    var voteAverage: Double? = nil
    var releaseDate: String? = nil
}

/// A user-created folder. `subfolders` is only ever populated one level deep
/// — a subfolder's own `subfolders` stays empty, enforced by `LibraryManager`
/// only ever creating a subfolder under a top-level folder.
struct LibraryFolder: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var items: [LibraryItem] = []
    var subfolders: [LibraryFolder] = []
    var dateAdded: Date = Date()

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    /// This folder's own items plus every subfolder's items pooled together —
    /// what the fanned-stack preview and "open folder" grid both show.
    var allItems: [LibraryItem] {
        items + subfolders.flatMap { $0.items }
    }
}

struct LibraryData: Codable {
    var animeItems: [LibraryItem] = []
    var movieItems: [LibraryItem] = []
    /// Only ever shown on the Anime tab.
    var animeFolders: [LibraryFolder] = []
    /// Only ever shown on the Film e Serie TV tab.
    var movieFolders: [LibraryFolder] = []
}

/// Which library a folder belongs to — a folder always lives in exactly one.
enum LibraryKind {
    case anime
    case movie
}

/// Where a title can be saved to from `AddToLibrarySheet`.
enum LibraryDestination: Hashable {
    case animeRoot
    case movieRoot
    case folder(UUID)
}
