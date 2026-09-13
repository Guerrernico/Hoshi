//
//  LibraryManager.swift
//  Hoshi
//
//  Adapted from LunaNew's LibraryManager — same JSON-file-in-Documents
//  persistence style as Hoshi's own ProgressManager (not LunaNew's
//  UserDefaults), and `ObservableObject`/`@Published` instead of
//  ProgressManager's NotificationCenter broadcast, since every view here
//  (both library tabs, the add-to-library sheet, folder detail pages) needs
//  live reactivity and there's no hot per-second writer to protect against
//  the way there is for playback progress — every mutation already runs on
//  the main thread from a button action, so no access queue is needed here.
//

import Foundation

@MainActor
final class LibraryManager: ObservableObject {
    static let shared = LibraryManager()

    @Published private(set) var data: LibraryData

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("LibraryData.json")
        self.fileURL = url
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(LibraryData.self, from: raw) {
            self.data = decoded
        } else {
            self.data = LibraryData()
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

    /// Wholesale-replaces the library — used only by the backup feature's
    /// restore path (see Hoshi/Backup/BackupManager.swift).
    func restore(_ newData: LibraryData) {
        data = newData
        save()
    }

    // MARK: - Root items (Anime / Film e Serie TV)

    func isSaved(tmdbId: Int, in destination: LibraryDestination) -> Bool {
        switch destination {
        case .animeRoot:
            return data.animeItems.contains { $0.id == tmdbId }
        case .movieRoot:
            return data.movieItems.contains { $0.id == tmdbId }
        case .folder(let folderId):
            return folder(id: folderId)?.items.contains { $0.id == tmdbId } ?? false
        }
    }

    /// Toggles `item`'s membership in `destination` — matches LunaNew's own
    /// add-to-collection behavior, where tapping an already-checked
    /// destination removes it instead of no-op'ing.
    func toggle(_ item: LibraryItem, in destination: LibraryDestination) {
        switch destination {
        case .animeRoot:
            if let idx = data.animeItems.firstIndex(where: { $0.id == item.id }) {
                data.animeItems.remove(at: idx)
            } else {
                data.animeItems.append(item)
            }
        case .movieRoot:
            if let idx = data.movieItems.firstIndex(where: { $0.id == item.id }) {
                data.movieItems.remove(at: idx)
            } else {
                data.movieItems.append(item)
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

    func removeFromRoot(tmdbId: Int, isMovie: Bool) {
        if isMovie {
            data.movieItems.removeAll { $0.id == tmdbId }
        } else {
            data.animeItems.removeAll { $0.id == tmdbId }
        }
        save()
    }

    // MARK: - Folders

    /// Top-level folder or subfolder with `id`, wherever it lives — searches
    /// both libraries since a bare `UUID` doesn't say which one it's in.
    func folder(id: UUID) -> LibraryFolder? {
        for top in data.animeFolders {
            if top.id == id { return top }
            if let sub = top.subfolders.first(where: { $0.id == id }) { return sub }
        }
        for top in data.movieFolders {
            if top.id == id { return top }
            if let sub = top.subfolders.first(where: { $0.id == id }) { return sub }
        }
        return nil
    }

    /// True for a top-level folder in either library; false for a subfolder
    /// or an id that doesn't exist. Subfolders can't have their own
    /// subfolders, so callers use this to hide that option.
    func isTopLevelFolder(id: UUID) -> Bool {
        data.animeFolders.contains { $0.id == id } || data.movieFolders.contains { $0.id == id }
    }

    func createFolder(name: String, kind: LibraryKind) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch kind {
        case .anime: data.animeFolders.append(LibraryFolder(name: trimmed))
        case .movie: data.movieFolders.append(LibraryFolder(name: trimmed))
        }
        save()
    }

    /// No-ops if `parentId` doesn't point at a top-level folder — subfolders
    /// can't have their own subfolders.
    func createSubfolder(in parentId: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = data.animeFolders.firstIndex(where: { $0.id == parentId }) {
            data.animeFolders[idx].subfolders.append(LibraryFolder(name: trimmed))
            save()
        } else if let idx = data.movieFolders.firstIndex(where: { $0.id == parentId }) {
            data.movieFolders[idx].subfolders.append(LibraryFolder(name: trimmed))
            save()
        }
    }

    func rename(folderId: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mutateFolder(id: folderId) { $0.name = trimmed }
        save()
    }

    func removeItem(_ tmdbId: Int, fromFolder folderId: UUID) {
        mutateFolder(id: folderId) { folder in
            folder.items.removeAll { $0.id == tmdbId }
        }
        save()
    }

    func deleteFolder(id: UUID) {
        if data.animeFolders.contains(where: { $0.id == id }) {
            data.animeFolders.removeAll { $0.id == id }
        } else if data.movieFolders.contains(where: { $0.id == id }) {
            data.movieFolders.removeAll { $0.id == id }
        } else {
            for i in data.animeFolders.indices {
                data.animeFolders[i].subfolders.removeAll { $0.id == id }
            }
            for i in data.movieFolders.indices {
                data.movieFolders[i].subfolders.removeAll { $0.id == id }
            }
        }
        save()
    }

    private func mutateFolder(id: UUID, _ mutation: (inout LibraryFolder) -> Void) {
        if let idx = data.animeFolders.firstIndex(where: { $0.id == id }) {
            mutation(&data.animeFolders[idx])
            return
        }
        for i in data.animeFolders.indices {
            if let subIdx = data.animeFolders[i].subfolders.firstIndex(where: { $0.id == id }) {
                mutation(&data.animeFolders[i].subfolders[subIdx])
                return
            }
        }
        if let idx = data.movieFolders.firstIndex(where: { $0.id == id }) {
            mutation(&data.movieFolders[idx])
            return
        }
        for i in data.movieFolders.indices {
            if let subIdx = data.movieFolders[i].subfolders.firstIndex(where: { $0.id == id }) {
                mutation(&data.movieFolders[i].subfolders[subIdx])
                return
            }
        }
    }
}
