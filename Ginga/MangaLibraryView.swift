//
//  MangaLibraryView.swift
//  Hoshi
//
//  "Manga" tab of the Manga/Comics section — root items and top-level
//  folders pooled into one sorted list, same shape as AnimeLibraryView/
//  MoviesLibraryView (see GingaLibraryManager/GingaLibrarySorter).
//

import SwiftUI

struct MangaLibraryView: View {
    @ObservedObject private var libraryManager = GingaLibraryManager.shared
    // So "Ultimo guardato" re-sorts live right after reading something,
    // instead of only on the next time this view appears — same reasoning
    // as AnimeLibraryView's sortRefreshTick, just via direct observation
    // since GingaReadProgressManager is already an ObservableObject.
    @ObservedObject private var readProgress = GingaReadProgressManager.shared
    @State private var selectedItem: GingaLibraryItem?
    @State private var showingCreateFolder = false
    @State private var newFolderName = ""
    @State private var renamingFolderId: UUID?
    @State private var renameText = ""
    @AppStorage("librarySort.manga") private var sortOption: LibrarySortOption = .byAddedDesc

    private var rootItems: [GingaLibraryItem] { libraryManager.data.mangaItems }
    private var folders: [GingaLibraryFolder] { libraryManager.data.mangaFolders }
    private var isEmpty: Bool { rootItems.isEmpty && folders.isEmpty }

    private var sortedEntries: [GingaLibraryDisplayEntry] {
        GingaLibrarySorter.sort(items: rootItems, subfolders: folders, by: sortOption)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "book.closed",
                        title: "La tua libreria manga è vuota",
                        message: "I manga che salvi dalla ricerca compariranno qui."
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
            .navigationTitle("Manga")
            .hoshiSwitchToAnimeButton()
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
                        DownloadedChaptersView()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Capitoli scaricati")
                }
            }
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedItem {
                    GingaDetailView(itemId: selectedItem.id, title: selectedItem.title, coverURL: selectedItem.coverURL, statusText: nil, kind: .manga)
                }
            }
        }
        .tint(.white)
        .alert("Nuova cartella", isPresented: $showingCreateFolder) {
            TextField("Nome cartella", text: $newFolderName)
            Button("Crea") {
                libraryManager.createFolder(name: newFolderName, kind: .manga)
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
    }

    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in if !isPresented { selectedItem = nil } }
        )
    }

    @ViewBuilder
    private func entryRow(_ entry: GingaLibraryDisplayEntry) -> some View {
        switch entry {
        case .item(let item):
            Button {
                selectedItem = item
            } label: {
                GingaLibraryEntryRow(item: item, kind: .manga)
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .contextMenu {
                Button {
                    libraryManager.setNotificationsEnabled(!item.notificationsEnabled, forItemId: item.id, kind: .manga)
                } label: {
                    Label(
                        item.notificationsEnabled ? "Disattiva notifiche" : "Attiva notifiche",
                        systemImage: item.notificationsEnabled ? "bell.slash" : "bell"
                    )
                }
                Button(role: .destructive) {
                    libraryManager.removeFromRoot(id: item.id, kind: .manga)
                } label: {
                    Label("Rimuovi dalla libreria", systemImage: "trash")
                }
            }
        case .subfolder(let folder):
            NavigationLink {
                GingaLibraryFolderDetailView(folderId: folder.id, kind: .manga)
            } label: {
                GingaLibrarySubfolderRow(subfolder: folder, kind: .manga)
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
}

#Preview {
    MangaLibraryView()
}
