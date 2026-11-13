//
//  GingaLibraryFolderDetailView.swift
//  Hoshi
//
//  A manga/comics library folder's own page — mirrors
//  Hoshi/Library/LibraryFolderDetailView.swift for GingaLibraryItem/
//  GingaLibraryFolder instead. Subfolders are only ever one level deep
//  (GingaLibraryManager enforces that, same as the video library), so
//  "Nuova sottocartella" only appears while inside a top-level folder.
//

import SwiftUI

struct GingaLibraryFolderDetailView: View {
    let folderId: UUID
    let kind: GingaModuleKind

    @ObservedObject private var libraryManager = GingaLibraryManager.shared
    // So "Ultimo guardato" re-sorts live right after reading something,
    // instead of only on the next time this view appears.
    @ObservedObject private var readProgress = GingaReadProgressManager.shared

    @State private var selectedItem: GingaLibraryItem?
    @State private var showingCreateSubfolder = false
    @State private var newFolderName = ""
    @State private var renamingSubfolderId: UUID?
    @State private var renameText = ""
    /// Keyed per folder (and so per subfolder, which has its own id) so every
    /// folder remembers its own ordering independently of the library root
    /// and of every other folder.
    @AppStorage private var sortOption: LibrarySortOption

    init(folderId: UUID, kind: GingaModuleKind) {
        self.folderId = folderId
        self.kind = kind
        _sortOption = AppStorage(wrappedValue: .byAdded, "librarySort.folder.\(folderId.uuidString)")
    }

    private var folder: GingaLibraryFolder? { libraryManager.folder(id: folderId) }
    private var isTopLevel: Bool { libraryManager.isTopLevelFolder(id: folderId) }

    private var sortedEntries: [GingaLibraryDisplayEntry] {
        guard let folder else { return [] }
        return GingaLibrarySorter.sort(items: folder.items, subfolders: folder.subfolders, by: sortOption)
    }

    var body: some View {
        ZStack {
            HoshiBackground()

            if let folder {
                if folder.items.isEmpty && folder.subfolders.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "folder",
                        title: "Cartella vuota",
                        message: "Aggiungi titoli da qui usando \"Aggiungi alla libreria\" nella pagina di un manga o fumetto."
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
                GingaDetailView(itemId: selectedItem.id, title: selectedItem.title, coverURL: selectedItem.coverURL, statusText: nil, kind: kind)
            }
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
    }

    @ViewBuilder
    private func entryRow(_ entry: GingaLibraryDisplayEntry) -> some View {
        switch entry {
        case .item(let item):
            Button {
                selectedItem = item
            } label: {
                GingaLibraryEntryRow(item: item, kind: kind)
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .contextMenu {
                Button {
                    libraryManager.setNotificationsEnabled(!item.notificationsEnabled, forItemId: item.id, kind: kind)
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
                GingaLibraryFolderDetailView(folderId: sub.id, kind: kind)
            } label: {
                GingaLibrarySubfolderRow(subfolder: sub, kind: kind)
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
}
