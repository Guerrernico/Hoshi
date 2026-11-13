//
//  LibraryFolderDetailView.swift
//  Hoshi
//
//  Adapted from LunaNew's CollectionDetailView, but as a list (Shirox's own
//  library list style — cover left, info stacked right, thin native List
//  separator between rows) rather than a grid — the grid layout stays on
//  AnimeLibraryView/MoviesLibraryView, this is the one screen that doesn't
//  use it. Subfolders are only ever one level deep (LibraryManager enforces
//  that), so "Nuova sottocartella" only appears while inside a top-level
//  folder, never while already inside a subfolder. Renaming or deleting a
//  folder/subfolder itself happens from a long-press context menu on its
//  row wherever it's listed (here, or back in the library screen) — not
//  from inside the folder's own page.
//

import SwiftUI

struct LibraryFolderDetailView: View {
    let folderId: UUID

    @ObservedObject private var libraryManager = LibraryManager.shared

    @State private var selectedItem: MediaCardItem?
    @State private var selectedModuleItem: LibraryItem?
    @State private var showingCreateSubfolder = false
    @State private var newFolderName = ""
    @State private var renamingSubfolderId: UUID?
    @State private var renameText = ""
    @State private var renamingItem: LibraryItem?
    /// Keyed per folder (and so per subfolder, which has its own id) so every
    /// folder remembers its own ordering independently of the library root
    /// and of every other folder.
    @AppStorage private var sortOption: LibrarySortOption
    /// Toggled (never read) by the .progressDataDidUpdate listener below —
    /// sortedEntries already reads ProgressManager live, so this exists
    /// only to force a body re-render for "Ultimo guardato" after watching
    /// something, instead of the list only catching up the next time this
    /// view happens to get rebuilt on its own.
    @State private var sortRefreshTick = false

    init(folderId: UUID) {
        self.folderId = folderId
        _sortOption = AppStorage(wrappedValue: .byAdded, "librarySort.folder.\(folderId.uuidString)")
    }

    private var folder: LibraryFolder? { libraryManager.folder(id: folderId) }
    private var isTopLevel: Bool { libraryManager.isTopLevelFolder(id: folderId) }

    private var sortedEntries: [LibraryFolderDisplayEntry] {
        guard let folder else { return [] }
        return LibrarySorter.sort(items: folder.items, subfolders: folder.subfolders, by: sortOption)
    }

    var body: some View {
        ZStack {
            HoshiBackground()

            if let folder {
                if folder.items.isEmpty && folder.subfolders.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "folder",
                        title: "Cartella vuota",
                        message: "Aggiungi titoli da qui usando il pulsante + nelle informazioni di un film, una serie TV o un anime."
                    )
                } else {
                    List {
                        ForEach(sortedEntries) { entry in
                            entryRow(entry)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.visible)
                }
            } else {
                ContentUnavailableCompat(
                    systemImage: "folder",
                    title: "Cartella non trovata",
                    message: "Questa cartella è stata eliminata."
                )
            }
        }
        .navigationTitle(folder?.name ?? "Cartella")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    ForEach(LibrarySortOption.allCases, id: \.self) { option in
                        Button {
                            sortOption = option
                        } label: {
                            if sortOption == option {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Ordina")
            }
            if isTopLevel {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingCreateSubfolder = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Nuova sottocartella")
                }
            }
        }
        .navigationDestination(isPresented: isShowingDetail) {
            if let selectedItem {
                MediaDetailView(item: selectedItem)
            }
        }
        .navigationDestination(isPresented: isShowingModuleDetail) {
            if let selectedModuleItem {
                ModuleLibraryDetailView(item: selectedModuleItem)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .progressDataDidUpdate)) { _ in
            sortRefreshTick.toggle()
        }
        .alert("Nuova sottocartella", isPresented: $showingCreateSubfolder) {
            TextField("Nome sottocartella", text: $newFolderName)
            Button("Crea") {
                libraryManager.createSubfolder(in: folderId, name: newFolderName)
                newFolderName = ""
            }
            Button("Annulla", role: .cancel) { newFolderName = "" }
        }
        .alert(
            "Rinomina sottocartella",
            isPresented: Binding(
                get: { renamingSubfolderId != nil },
                set: { if !$0 { renamingSubfolderId = nil } }
            )
        ) {
            TextField("Nome sottocartella", text: $renameText)
            Button("Salva") {
                if let id = renamingSubfolderId {
                    libraryManager.rename(folderId: id, to: renameText)
                }
            }
            Button("Annulla", role: .cancel) {}
        }
        .libraryTitleRename(item: $renamingItem)
    }

    @ViewBuilder
    private func entryRow(_ entry: LibraryFolderDisplayEntry) -> some View {
        switch entry {
        case .item(let item):
            Button {
                if item.moduleSource != nil {
                    selectedModuleItem = item
                } else {
                    selectedItem = mediaCardItem(for: item)
                }
            } label: {
                LibraryEntryRow(item: item)
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .contextMenu {
                Button {
                    renamingItem = item
                } label: {
                    Label("Rinomina titolo", systemImage: "pencil")
                }
                Button {
                    libraryManager.setNotificationsEnabled(!item.notificationsEnabled, forItemId: item.id, isMovie: item.isMovie)
                } label: {
                    Label(
                        item.notificationsEnabled ? "Disattiva notifiche" : "Attiva notifiche",
                        systemImage: item.notificationsEnabled ? "bell.slash" : "bell"
                    )
                }
                Button(role: .destructive) {
                    libraryManager.removeItem(item.id, fromFolder: folderId)
                } label: {
                    Label("Rimuovi dalla cartella", systemImage: "trash")
                }
            }
        case .subfolder(let sub):
            NavigationLink {
                LibraryFolderDetailView(folderId: sub.id)
            } label: {
                LibrarySubfolderRow(subfolder: sub)
            }
            .listRowBackground(Color.clear)
            .contextMenu {
                Button {
                    renameText = sub.name
                    renamingSubfolderId = sub.id
                } label: {
                    Label("Rinomina", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    libraryManager.deleteFolder(id: sub.id)
                } label: {
                    Label("Elimina", systemImage: "trash")
                }
            }
        }
    }

    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in if !isPresented { selectedItem = nil } }
        )
    }

    private var isShowingModuleDetail: Binding<Bool> {
        Binding(
            get: { selectedModuleItem != nil },
            set: { isPresented in if !isPresented { selectedModuleItem = nil } }
        )
    }

    private func mediaCardItem(for item: LibraryItem) -> MediaCardItem {
        MediaCardItem(
            id: item.id,
            title: item.title,
            posterPath: item.posterPath,
            backdropPath: nil,
            mediaType: item.isMovie ? .movie : .tv,
            year: nil,
            voteAverage: item.voteAverage
        )
    }
}
