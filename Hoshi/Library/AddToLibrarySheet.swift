//
//  AddToLibrarySheet.swift
//  Hoshi
//
//  Adapted from LunaNew's AddToCollectionView — the sheet MediaDetailView's
//  "+" button opens. Two differences from LunaNew, both per the user's own
//  spec: two fixed root destinations at the top ("Libreria Anime" / "Libreria
//  Film e Serie TV", picked manually rather than inferred from media type,
//  since a TV show detail screen can't tell an anime from a regular show on
//  its own), and no default "Bookmarks" collection — folders are opt-in and
//  shared between both root libraries.
//

import SwiftUI

struct AddToLibrarySheet: View {
    let item: LibraryItem

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var libraryManager = LibraryManager.shared

    @State private var expandedFolders: Set<UUID> = []
    @State private var showingCreateFolder = false
    @State private var creatingSubfolderFor: UUID?
    @State private var newFolderName = ""

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    Section {
                        destinationRow(title: "Libreria Anime", systemImage: "sparkles", destination: .animeRoot)
                        destinationRow(title: "Libreria Film e Serie TV", systemImage: "film.stack", destination: .movieRoot)
                    }
                    .listRowBackground(Color.white.opacity(0.06))

                    Section("Cartelle") {
                        if libraryManager.data.folders.isEmpty {
                            Text("Nessuna cartella creata")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(libraryManager.data.folders) { folder in
                                folderBlock(folder)
                            }
                        }

                        Button {
                            showingCreateFolder = true
                        } label: {
                            Label("Crea nuova cartella", systemImage: "folder.badge.plus")
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Aggiungi alla libreria")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fatto") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
        .alert("Nuova cartella", isPresented: $showingCreateFolder) {
            TextField("Nome cartella", text: $newFolderName)
            Button("Crea") {
                libraryManager.createFolder(name: newFolderName)
                newFolderName = ""
            }
            Button("Annulla", role: .cancel) { newFolderName = "" }
        } message: {
            Text("Scegli un nome per la nuova cartella")
        }
        .alert(
            "Nuova sottocartella",
            isPresented: Binding(
                get: { creatingSubfolderFor != nil },
                set: { if !$0 { creatingSubfolderFor = nil } }
            )
        ) {
            TextField("Nome sottocartella", text: $newFolderName)
            Button("Crea") {
                if let parentId = creatingSubfolderFor {
                    libraryManager.createSubfolder(in: parentId, name: newFolderName)
                    expandedFolders.insert(parentId)
                }
                newFolderName = ""
            }
            Button("Annulla", role: .cancel) { newFolderName = "" }
        } message: {
            Text("Scegli un nome per la nuova sottocartella")
        }
    }

    @ViewBuilder
    private func destinationRow(title: String, systemImage: String, destination: LibraryDestination) -> some View {
        let isSaved = libraryManager.isSaved(tmdbId: item.id, in: destination)
        Button {
            libraryManager.toggle(item, in: destination)
        } label: {
            HStack {
                Image(systemName: systemImage)
                    .foregroundStyle(.white)
                Text(title)
                    .foregroundStyle(.white)
                Spacer()
                if isSaved {
                    Image(systemName: "checkmark")
                        .foregroundStyle(HoshiPalette.uiAccent)
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func folderBlock(_ folder: LibraryFolder) -> some View {
        let isSaved = libraryManager.isSaved(tmdbId: item.id, in: .folder(folder.id))
        HStack {
            Button {
                libraryManager.toggle(item, in: .folder(folder.id))
            } label: {
                HStack {
                    Image(systemName: "folder")
                        .foregroundStyle(.white)
                    Text(folder.name)
                        .foregroundStyle(.white)
                    Spacer()
                    if isSaved {
                        Image(systemName: "checkmark")
                            .foregroundStyle(HoshiPalette.uiAccent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    creatingSubfolderFor = folder.id
                } label: {
                    Label("Nuova sottocartella", systemImage: "folder.badge.plus")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }

            if !folder.subfolders.isEmpty {
                Button {
                    if expandedFolders.contains(folder.id) {
                        expandedFolders.remove(folder.id)
                    } else {
                        expandedFolders.insert(folder.id)
                    }
                } label: {
                    Image(systemName: expandedFolders.contains(folder.id) ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }

        if expandedFolders.contains(folder.id) {
            ForEach(folder.subfolders) { sub in
                let subIsSaved = libraryManager.isSaved(tmdbId: item.id, in: .folder(sub.id))
                Button {
                    libraryManager.toggle(item, in: .folder(sub.id))
                } label: {
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.white)
                        Text(sub.name)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        Spacer()
                        if subIsSaved {
                            Image(systemName: "checkmark")
                                .foregroundStyle(HoshiPalette.uiAccent)
                        }
                    }
                    .padding(.leading, 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
