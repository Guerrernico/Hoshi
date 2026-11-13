//
//  GingaLibraryManager.swift
//  Hoshi
//
//  Saved-manga/comics persistence for Ginga — same JSON-file-in-Documents
//  pattern and folder shape as Hoshi/Library/LibraryManager.swift, adapted
//  for AniList/Comic Vine-sourced items (an Int id, not necessarily a TMDB
//  one) instead of LibraryItem's TMDB-specific fields. One store serving
//  both kinds, same as LibraryManager serves both anime and movies — manga
//  and comics each get their own root items + top-level folders, never
//  mixed.
//
//  Replaces the earlier MangaLibraryManager (a flat list, no folders) now
//  that "choose where to save it" was asked for — migrates that file's
//  saved items into mangaItems once, the first time this loads, rather than
//  silently losing them.
//

import Foundation

struct GingaLibraryItem: Identifiable, Codable, Equatable, Hashable {
    let id: Int
    let title: String
    let coverURL: String?
    let totalChapters: Int?
    let dateAdded: Date
    /// Opt-in per title for the manual "controlla aggiornamenti" check (see
    /// Ginga/Modules/MangaUpdatesChecker.swift) — mirrors
    /// LibraryItem.notificationsEnabled on the video side.
    var notificationsEnabled: Bool = false

    init(id: Int, title: String, coverURL: String?, totalChapters: Int?, dateAdded: Date = Date(), notificationsEnabled: Bool = false) {
        self.id = id
        self.title = title
        self.coverURL = coverURL
        self.totalChapters = totalChapters
        self.dateAdded = dateAdded
        self.notificationsEnabled = notificationsEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, coverURL, totalChapters, dateAdded, notificationsEnabled
    }
}

extension GingaLibraryItem {
    /// See the same custom init(from:) on LibraryItem — without it,
    /// decoding a backup made before `notificationsEnabled` existed throws
    /// keyNotFound and the whole import fails.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        coverURL = try container.decodeIfPresent(String.self, forKey: .coverURL)
        totalChapters = try container.decodeIfPresent(Int.self, forKey: .totalChapters)
        dateAdded = try container.decode(Date.self, forKey: .dateAdded)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
    }
}

struct GingaLibraryFolder: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var items: [GingaLibraryItem]
    var subfolders: [GingaLibraryFolder]
    let dateAdded: Date

    init(name: String) {
        id = UUID()
        self.name = name
        items = []
        subfolders = []
        dateAdded = Date()
    }

    /// Pooled with every subfolder's own items — same role as LibraryFolder.allItems.
    var allItems: [GingaLibraryItem] {
        items + subfolders.flatMap(\.allItems)
    }
}

struct GingaLibraryData: Codable {
    var mangaItems: [GingaLibraryItem] = []
    var mangaFolders: [GingaLibraryFolder] = []
    var comicItems: [GingaLibraryItem] = []
    var comicFolders: [GingaLibraryFolder] = []
}

enum GingaLibraryDestination: Equatable {
    case root(GingaModuleKind)
    case folder(UUID)
}

@MainActor
final class GingaLibraryManager: ObservableObject {
    static let shared = GingaLibraryManager()

    @Published private(set) var data: GingaLibraryData

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("GingaLibraryData.json")
        self.fileURL = url
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(GingaLibraryData.self, from: raw) {
            self.data = decoded
        } else if let legacyRaw = try? Data(contentsOf: Self.documentsDirectory.appendingPathComponent("MangaLibraryData.json")),
                  let legacyItems = try? JSONDecoder().decode([GingaLibraryItem].self, from: legacyRaw) {
            self.data = GingaLibraryData(mangaItems: legacyItems, mangaFolders: [], comicItems: [], comicFolders: [])
        } else {
            self.data = GingaLibraryData()
        }
    }

    private func save() {
        let snapshot = data
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }

    /// Wholesale-replaces the current library — same semantics as
    /// LibraryManager's own restore(_:), used by BackupManager.
    func restore(_ newData: GingaLibraryData) {
        data = newData
        save()
    }

    // MARK: - Root items

    func isSaved(id: Int, in destination: GingaLibraryDestination) -> Bool {
        switch destination {
        case .root(.manga): return data.mangaItems.contains { $0.id == id }
        case .root(.comic): return data.comicItems.contains { $0.id == id }
        case .folder(let folderId): return folder(id: folderId)?.items.contains { $0.id == id } ?? false
        }
    }

    /// True if `id` is saved anywhere at all — either library, root or any
    /// folder. Used by the detail screen's save button, which offers both
    /// libraries at once (see GingaAddToLibrarySheet) and so shouldn't care
    /// which one actually holds it, only that it's saved somewhere.
    func isSavedAnywhereAtAll(id: Int) -> Bool {
        if data.mangaItems.contains(where: { $0.id == id }) { return true }
        if data.comicItems.contains(where: { $0.id == id }) { return true }
        if data.mangaFolders.contains(where: { $0.allItems.contains { $0.id == id } }) { return true }
        if data.comicFolders.contains(where: { $0.allItems.contains { $0.id == id } }) { return true }
        return false
    }

    /// Toggles `item`'s membership in `destination` — matches LibraryManager's
    /// own toggle-not-just-add behavior.
    func toggle(_ item: GingaLibraryItem, in destination: GingaLibraryDestination) {
        switch destination {
        case .root(.manga):
            if let idx = data.mangaItems.firstIndex(where: { $0.id == item.id }) {
                data.mangaItems.remove(at: idx)
            } else {
                data.mangaItems.append(item)
            }
        case .root(.comic):
            if let idx = data.comicItems.firstIndex(where: { $0.id == item.id }) {
                data.comicItems.remove(at: idx)
            } else {
                data.comicItems.append(item)
            }
        case .folder(let folderId):
            mutateFolder(id: folderId) { folder in
                if let idx = folder.items.firstIndex(where: { $0.id == item.id }) {
                    folder.items.remove(at: idx)
                } else {
                    folder.items.append(item)
                }
            }
        }
        save()
    }

    func removeFromRoot(id: Int, kind: GingaModuleKind) {
        switch kind {
        case .manga: data.mangaItems.removeAll { $0.id == id }
        case .comic: data.comicItems.removeAll { $0.id == id }
        }
        save()
    }

    /// Opt-in/out of the manual "controlla aggiornamenti" check for every
    /// copy of this title (root or in any folder) — mirrors
    /// LibraryManager.setNotificationsEnabled. Scoped by `kind`, same as
    /// removeFromRoot(id:kind:), since a manga id and a comic id come from
    /// different source APIs (AniList vs Comic Vine) and could in theory
    /// collide.
    func setNotificationsEnabled(_ enabled: Bool, forItemId id: Int, kind: GingaModuleKind) {
        switch kind {
        case .manga:
            Self.mutateMatching(&data.mangaItems, id: id) { $0.notificationsEnabled = enabled }
            Self.mutateMatching(inFolders: &data.mangaFolders, id: id) { $0.notificationsEnabled = enabled }
        case .comic:
            Self.mutateMatching(&data.comicItems, id: id) { $0.notificationsEnabled = enabled }
            Self.mutateMatching(inFolders: &data.comicFolders, id: id) { $0.notificationsEnabled = enabled }
        }
        save()
    }

    private static func mutateMatching(_ items: inout [GingaLibraryItem], id: Int, _ mutation: (inout GingaLibraryItem) -> Void) {
        for index in items.indices where items[index].id == id {
            mutation(&items[index])
        }
    }

    private static func mutateMatching(inFolders folders: inout [GingaLibraryFolder], id: Int, _ mutation: (inout GingaLibraryItem) -> Void) {
        for index in folders.indices {
            mutateMatching(&folders[index].items, id: id, mutation)
            mutateMatching(inFolders: &folders[index].subfolders, id: id, mutation)
        }
    }

    /// Every title of `kind` (root or in any folder) opted into the manual
    /// "controlla aggiornamenti" check — kept separate by kind since a
    /// manga title should only ever be re-searched against manga modules,
    /// never comic ones (and vice versa), same as
    /// MangaServiceManager.activeServices(kind:) already keeps them apart.
    func notificationEnabledItems(kind: GingaModuleKind) -> [GingaLibraryItem] {
        switch kind {
        case .manga:
            return (data.mangaItems + data.mangaFolders.flatMap(\.allItems)).filter(\.notificationsEnabled)
        case .comic:
            return (data.comicItems + data.comicFolders.flatMap(\.allItems)).filter(\.notificationsEnabled)
        }
    }

    // MARK: - Folders

    func folder(id: UUID) -> GingaLibraryFolder? {
        for top in data.mangaFolders {
            if top.id == id { return top }
            if let sub = top.subfolders.first(where: { $0.id == id }) { return sub }
        }
        for top in data.comicFolders {
            if top.id == id { return top }
            if let sub = top.subfolders.first(where: { $0.id == id }) { return sub }
        }
        return nil
    }

    func isTopLevelFolder(id: UUID) -> Bool {
        data.mangaFolders.contains { $0.id == id } || data.comicFolders.contains { $0.id == id }
    }

    func createFolder(name: String, kind: GingaModuleKind) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch kind {
        case .manga: data.mangaFolders.append(GingaLibraryFolder(name: trimmed))
        case .comic: data.comicFolders.append(GingaLibraryFolder(name: trimmed))
        }
        save()
    }

    /// No-ops if `parentId` doesn't point at a top-level folder — subfolders
    /// can't have their own subfolders.
    func createSubfolder(in parentId: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = data.mangaFolders.firstIndex(where: { $0.id == parentId }) {
            data.mangaFolders[idx].subfolders.append(GingaLibraryFolder(name: trimmed))
            save()
        } else if let idx = data.comicFolders.firstIndex(where: { $0.id == parentId }) {
            data.comicFolders[idx].subfolders.append(GingaLibraryFolder(name: trimmed))
            save()
        }
    }

    func rename(folderId: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateFolder(id: folderId) { $0.name = trimmed }
        save()
    }

    func removeItem(_ id: Int, fromFolder folderId: UUID) {
        mutateFolder(id: folderId) { folder in
            folder.items.removeAll { $0.id == id }
        }
        save()
    }

    func deleteFolder(id: UUID) {
        if data.mangaFolders.contains(where: { $0.id == id }) {
            data.mangaFolders.removeAll { $0.id == id }
        } else if data.comicFolders.contains(where: { $0.id == id }) {
            data.comicFolders.removeAll { $0.id == id }
        } else {
            for i in data.mangaFolders.indices {
                data.mangaFolders[i].subfolders.removeAll { $0.id == id }
            }
            for i in data.comicFolders.indices {
                data.comicFolders[i].subfolders.removeAll { $0.id == id }
            }
        }
        save()
    }

    private func mutateFolder(id: UUID, _ mutation: (inout GingaLibraryFolder) -> Void) {
        if let idx = data.mangaFolders.firstIndex(where: { $0.id == id }) {
            mutation(&data.mangaFolders[idx])
            return
        }
        for i in data.mangaFolders.indices {
            if let subIdx = data.mangaFolders[i].subfolders.firstIndex(where: { $0.id == id }) {
                mutation(&data.mangaFolders[i].subfolders[subIdx])
                return
            }
        }
        if let idx = data.comicFolders.firstIndex(where: { $0.id == id }) {
            mutation(&data.comicFolders[idx])
            return
        }
        for i in data.comicFolders.indices {
            if let subIdx = data.comicFolders[i].subfolders.firstIndex(where: { $0.id == id }) {
                mutation(&data.comicFolders[i].subfolders[subIdx])
                return
            }
        }
    }
}
