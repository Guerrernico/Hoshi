//
//  AddToLibrarySheet.swift
//  Hoshi
//
//  Adapted from LunaNew's AddToCollectionView — the sheet MediaDetailView's
//  "+" button opens. Differences from LunaNew, both per the user's own
//  spec: two fixed root destinations ("Libreria Anime" / "Libreria Film e
//  Serie TV", picked manually rather than inferred from media type, since a
//  detail screen can't tell an anime from a regular show on its own), each
//  with its own separate folder list — a folder created under Anime never
//  shows up under Film e Serie TV and vice versa — and no default
//  "Bookmarks" collection.
//

import SwiftUI

struct AddToLibrarySheet: View {
    let item: LibraryItem

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var libraryManager = LibraryManager.shared

    @State private var expandedFolders: Set<UUID> = []
    @State private var creatingFolderKind: LibraryKind?
    @State private var creatingSubfolderFor: UUID?
    @State private var newFolderName = ""

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    librarySection(
                        title: "Libreria Anime",
                        rootTitle: "Libreria Anime",
                        rootSystemImage: "sparkles",
                        rootDestination: .animeRoot,
                        folders: libraryManager.data.animeFolders,
                        kind: .anime
                    )
                    librarySection(
                        title: "Libreria Film e Serie TV",
                        rootTitle: "Libreria Film e Serie TV",
                        rootSystemImage: "film.stack",
                        rootDestination: .movieRoot,
                        folders: libraryManager.data.movieFolders,
                        kind: .movie
                    )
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
        .alert(
            "Nuova cartella",
            isPresented: Binding(
                get: { creatingFolderKind != nil },
                set: { if !$0 { creatingFolderKind = nil } }
            )
        ) {
            TextField("Nome cartella", text: $newFolderName)
            Button("Crea") {
                if let kind = creatingFolderKind {
                    libraryManager.createFolder(name: newFolderName, kind: kind)
                }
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
    private func librarySection(
        title: String,
        rootTitle: String,
        rootSystemImage: String,
        rootDestination: LibraryDestination,
        folders: [LibraryFolder],
        kind: LibraryKind
    ) -> some View {
        Section(title) {
            destinationRow(title: rootTitle, systemImage: rootSystemImage, destination: rootDestination)

            ForEach(folders) { folder in
                folderBlock(folder)
            }

            Button {
                creatingFolderKind = kind
            } label: {
                Label("Crea nuova cartella", systemImage: "folder.badge.plus")
            }
        }
        .listRowBackground(Color.white.opacity(0.06))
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

            Button {
                creatingSubfolderFor = folder.id
            } label: {
                Image(systemName: "folder.badge.plus")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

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
