//
//  MangaLibraryManager.swift
//  Hoshi
//
//  Saved-manga persistence for Ginga — same JSON-file-in-Documents pattern
//  as Hoshi/Library/LibraryManager.swift, but its own file/store: manga
//  entries are keyed by AniList id, not a TMDB one, and carry different
//  fields (chapter count instead of season/episode structure). No folders
//  for now — a flat saved list, the simplest thing that supports the
//  search → save → open → pick a chapter flow this was built for.
//

import Foundation

struct MangaLibraryItem: Identifiable, Codable, Equatable {
    let id: Int
    let title: String
    let coverURL: String?
    let totalChapters: Int?
    let dateAdded: Date

    init(id: Int, title: String, coverURL: String?, totalChapters: Int?, dateAdded: Date = Date()) {
        self.id = id
        self.title = title
        self.coverURL = coverURL
        self.totalChapters = totalChapters
        self.dateAdded = dateAdded
    }
}

@MainActor
final class MangaLibraryManager: ObservableObject {
    static let shared = MangaLibraryManager()

    @Published private(set) var items: [MangaLibraryItem]

    private let fileURL: URL
    private static let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    private init() {
        let url = Self.documentsDirectory.appendingPathComponent("MangaLibraryData.json")
        self.fileURL = url
        if let raw = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([MangaLibraryItem].self, from: raw) {
            self.items = decoded
        } else {
            self.items = []
        }
    }

    func isSaved(id: Int) -> Bool {
        items.contains { $0.id == id }
    }

    func toggle(_ item: MangaLibraryItem) {
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items.remove(at: idx)
        } else {
            items.append(item)
        }
        save()
    }

    func remove(id: Int) {
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
        let snapshot = items
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            try? encoded.write(to: url, options: .atomic)
        }
    }
}
