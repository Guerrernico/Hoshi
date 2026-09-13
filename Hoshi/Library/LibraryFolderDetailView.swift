//
//  LibraryFolderDetailView.swift
//  Hoshi
//
//  Adapted from LunaNew's CollectionDetailView — the full grid a folder
//  opens into. Subfolders are only ever one level deep (LibraryManager
//  enforces that), so "Nuova sottocartella" only appears while inside a
//  top-level folder, never while already inside a subfolder. Renaming or
//  deleting a folder/subfolder itself happens from a long-press context
//  menu on its row/cell wherever it's listed (here, or back in the library
//  screen) — not from inside the folder's own page.
//

import SwiftUI

struct LibraryFolderDetailView: View {
    let folderId: UUID

    @ObservedObject private var libraryManager = LibraryManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedItem: MediaCardItem?
    @State private var showingCreateSubfolder = false
    @State private var newFolderName = ""
    @State private var renamingSubfolderId: UUID?
    @State private var renameText = ""

    private let gridColumns = [GridItem(.adaptive(minimum: 120), spacing: 16)]

    private var folder: LibraryFolder? { libraryManager.folder(id: folderId) }
    private var isTopLevel: Bool { libraryManager.isTopLevelFolder(id: folderId) }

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
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(folder.subfolders) { sub in
                                NavigationLink {
                                    LibraryFolderDetailView(folderId: sub.id)
                                } label: {
                                    subfolderCell(sub)
                                }
                                .buttonStyle(.plain)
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

                            ForEach(folder.items) { item in
                                Button {
                                    selectedItem = mediaCardItem(for: item)
                                } label: {
                                    itemCell(item)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        libraryManager.removeItem(item.id, fromFolder: folderId)
                                    } label: {
                                        Label("Rimuovi dalla cartella", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding()
                    }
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

    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in if !isPresented { selectedItem = nil } }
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
            voteAverage: nil
        )
    }

    @ViewBuilder
    private func itemCell(_ item: LibraryItem) -> some View {
        VStack(spacing: 6) {
            AsyncImage(url: item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: item.isMovie ? "film" : "tv").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: 120, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)

            Text(item.title)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(1)
                .foregroundStyle(.white)
        }
        .frame(width: 120)
    }

    @ViewBuilder
    private func subfolderCell(_ sub: LibraryFolder) -> some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.08))
                .frame(width: 120, height: 180)
                .overlay(
                    VStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(.white.opacity(0.6))
                        Text("\(sub.items.count) titoli")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                )

            Text(sub.name)
                .font(.caption)
                .fontWeight(.semibold)
                .lineLimit(1)
                .foregroundStyle(.white)
        }
        .frame(width: 120)
    }
}
