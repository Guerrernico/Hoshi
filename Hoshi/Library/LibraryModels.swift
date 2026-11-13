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
    /// Present only for a title saved directly from a module's own catalog
    /// (see ModuleCatalogSearchView) instead of matched against TMDB — some
    /// modules cover titles TMDB has wrong or badly incomplete (e.g. a
    /// TMDB entry that lists 1 episode for a season the module itself lists
    /// 51 for), so this is the only way to reopen and play it purely from
    /// the module, with no TMDB lookup involved at all. `id` for such an
    /// item is a synthetic negative number (see
    /// LibraryItem.syntheticModuleId) rather than a real TMDB id.
    var moduleSource: ModuleLibrarySource? = nil
    /// The user's own title for this entry, used everywhere the library shows
    /// it and as the name searched for in modules (see LibraryManager.setCustomTitle).
    /// Stored on the item itself, so it goes away with the title when it's
    /// removed from the library, and survives relaunches with the rest of it.
    var customTitle: String? = nil
    /// Opt-in per title for the manual "controlla aggiornamenti" check (see
    /// Hoshi/Modules/UpdatesChecker.swift) — off by default so the check
    /// doesn't have to re-search every title ever saved, including ones
    /// already finished and just left in the library.
    var notificationsEnabled: Bool = false

    var displayTitle: String { customTitle ?? title }

    private enum CodingKeys: String, CodingKey {
        case id, title, posterPath, isMovie, dateAdded, voteAverage, releaseDate, moduleSource, customTitle, notificationsEnabled
    }
}

extension LibraryItem {
    /// Swift's synthesized Decodable requires every non-Optional key to be
    /// present even when the property has a Swift-level default — without
    /// this, decoding a backup made before `notificationsEnabled` existed
    /// throws keyNotFound and the whole import fails (every other property
    /// here is either required-and-always-present or already Optional,
    /// which synthesis already defaults to nil on its own).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        posterPath = try container.decodeIfPresent(String.self, forKey: .posterPath)
        isMovie = try container.decode(Bool.self, forKey: .isMovie)
        dateAdded = try container.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
        voteAverage = try container.decodeIfPresent(Double.self, forKey: .voteAverage)
        releaseDate = try container.decodeIfPresent(String.self, forKey: .releaseDate)
        moduleSource = try container.decodeIfPresent(ModuleLibrarySource.self, forKey: .moduleSource)
        customTitle = try container.decodeIfPresent(String.self, forKey: .customTitle)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
    }
}

/// What's needed to reopen a module-saved LibraryItem with no TMDB
/// involved: which module it came from (by id, so a later rename/update of
/// the module's own metadata doesn't orphan it) and that module's own detail
/// page URL for this title.
struct ModuleLibrarySource: Codable, Equatable {
    let serviceId: UUID
    /// Kept alongside `serviceId` purely for display (e.g. "Aggiunto da
    /// AnimeUnity") in case the module is later removed and can't be looked
    /// up by id anymore.
    let sourceName: String
    let href: String
    let posterURL: String?
}

extension LibraryItem {
    /// A stable, deterministic stand-in for a TMDB id so a module-saved item
    /// can flow through every existing id-keyed system (LibraryManager's own
    /// dedup, ProgressManager, download tracking) unchanged. Negative and
    /// derived from a hash of (module, href) — TMDB ids are always positive,
    /// so this can never collide with a real one, and the same module title
    /// always maps back to the same id across saves/relaunches.
    static func syntheticModuleId(serviceId: UUID, href: String) -> Int {
        let digest = "\(serviceId.uuidString)|\(href)".sha256
        let truncated = UInt32(digest.prefix(8), radix: 16) ?? 1
        return -Int(truncated) - 1
    }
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
