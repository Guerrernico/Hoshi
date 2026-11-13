//
//  MoviesLibraryView.swift
//  Hoshi
//

import SwiftUI

struct MoviesLibraryView: View {
    @ObservedObject private var libraryManager = LibraryManager.shared
    @State private var selectedItem: MediaCardItem?
    @State private var selectedModuleItem: LibraryItem?
    @State private var showingCreateFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolderId: UUID?
    @State private var renameText = ""
    @State private var renamingItem: LibraryItem?
    @AppStorage("librarySort.movies") private var sortOption: LibrarySortOption = .byAddedDesc
    /// Toggled (never read) by the .progressDataDidUpdate listener below —
    /// sortedEntries already reads ProgressManager live, so this exists
    /// only to force a body re-render for "Ultimo guardato" after watching
    /// something, instead of the list only catching up the next time this
    /// view happens to get rebuilt on its own.
    @State private var sortRefreshTick = false

    private var rootItems: [LibraryItem] {
        libraryManager.data.movieItems
    }

    private var folders: [LibraryFolder] {
        libraryManager.data.movieFolders
    }

    private var isEmpty: Bool {
        rootItems.isEmpty && folders.isEmpty
    }

    /// Root items and top-level folders pooled into one ordered list — the
    /// same LibrarySorter/LibraryFolderDisplayEntry mechanism
    /// LibraryFolderDetailView already uses to mix a folder's own items and
    /// subfolders (same sort menu too), reused here so the library reads as
    /// a single list instead of a separate "I tuoi titoli" shelf sitting
    /// above the folders.
    private var sortedEntries: [LibraryFolderDisplayEntry] {
        LibrarySorter.sort(items: rootItems, subfolders: folders, by: sortOption)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "film.stack",
                        title: "La tua libreria è vuota",
                        message: "I film e le serie TV che salvi dai moduli esterni compariranno qui."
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
            }
            .navigationTitle("Film e Serie TV")
            .hoshiSwitchToMangaButton()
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
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingCreateFolder = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Nuova cartella")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DownloadedEpisodesView()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Episodi scaricati")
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
        }
        .tint(.white)
        .alert("Nuova cartella", isPresented: $showingCreateFolder) {
            TextField("Nome cartella", text: $newFolderName)
            Button("Crea") {
                libraryManager.createFolder(name: newFolderName, kind: .movie)
                newFolderName = ""
            }
            Button("Annulla", role: .cancel) { newFolderName = "" }
        }
        .alert(
            "Rinomina cartella",
            isPresented: Binding(
                get: { renamingFolderId != nil },
                set: { if !$0 { renamingFolderId = nil } }
            )
        ) {
            TextField("Nome cartella", text: $renameText)
            Button("Salva") {
                if let id = renamingFolderId {
                    libraryManager.rename(folderId: id, to: renameText)
                }
            }
            Button("Annulla", role: .cancel) {}
        }
        .libraryTitleRename(item: $renamingItem)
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
                    libraryManager.removeFromRoot(tmdbId: item.id, isMovie: item.isMovie)
                } label: {
                    Label("Rimuovi dalla libreria", systemImage: "trash")
                }
            }
        case .subfolder(let folder):
            NavigationLink {
                LibraryFolderDetailView(folderId: folder.id)
            } label: {
                LibrarySubfolderRow(subfolder: folder)
            }
            .listRowBackground(Color.clear)
            .contextMenu {
                Button {
                    renameText = folder.name
                    renamingFolderId = folder.id
                } label: {
                    Label("Rinomina", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    libraryManager.deleteFolder(id: folder.id)
                } label: {
                    Label("Elimina", systemImage: "trash")
                }
            }
        }
    }

    private func mediaCardItem(for item: LibraryItem) -> MediaCardItem {
        MediaCardItem(
            id: item.id,
            title: item.title,
            posterPath: item.posterPath,
            backdropPath: nil,
            mediaType: item.isMovie ? .movie : .tv,
            year: nil,
            voteAverage: nil
        )
    }
}

#Preview {
    MoviesLibraryView()
}
