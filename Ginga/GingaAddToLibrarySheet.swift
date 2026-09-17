//
//  GingaAddToLibrarySheet.swift
//  Hoshi
//
//  The "where do you want to save this" sheet GingaDetailView's save button
//  opens — mirrors Hoshi/Library/AddToLibrarySheet.swift, showing both
//  libraries (Manga and Comics) together rather than picking one for the
//  caller: which library a title came from (AniList vs Comic Vine search)
//  doesn't have to dictate which one it gets filed under — a comic found
//  via AniList, or a manga found via Comic Vine, can still go wherever the
//  user actually wants it.
//

import SwiftUI

struct GingaAddToLibrarySheet: View {
    let item: GingaLibraryItem

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var libraryManager = GingaLibraryManager.shared

    @State private var expandedFolders: Set<UUID> = []
    @State private var creatingFolderKind: GingaModuleKind?
    @State private var creatingSubfolderFor: UUID?
    @State private var newFolderName = ""

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    librarySection(
                        title: "Libreria Manga",
                        rootSystemImage: "book.closed",
                        rootDestination: .root(.manga),
                        folders: libraryManager.data.mangaFolders,
                        kind: .manga
                    )
                    librarySection(
                        title: "Libreria Comics",
                        rootSystemImage: "text.book.closed",
                        rootDestination: .root(.comic),
                        folders: libraryManager.data.comicFolders,
                        kind: .comic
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
        rootSystemImage: String,
        rootDestination: GingaLibraryDestination,
        folders: [GingaLibraryFolder],
        kind: GingaModuleKind
    ) -> some View {
        Section(title) {
            destinationRow(title: title, systemImage: rootSystemImage, destination: rootDestination)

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
    private func destinationRow(title: String, systemImage: String, destination: GingaLibraryDestination) -> some View {
        let isSaved = libraryManager.isSaved(id: item.id, in: destination)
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
    private func folderBlock(_ folder: GingaLibraryFolder) -> some View {
        let isSaved = libraryManager.isSaved(id: item.id, in: .folder(folder.id))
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
                let subIsSaved = libraryManager.isSaved(id: item.id, in: .folder(sub.id))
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
