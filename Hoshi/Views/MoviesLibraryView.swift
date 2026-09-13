//
//  MoviesLibraryView.swift
//  Hoshi
//

import SwiftUI

struct MoviesLibraryView: View {
    @ObservedObject private var libraryManager = LibraryManager.shared
    @State private var selectedItem: MediaCardItem?

    private var rootItems: [LibraryItem] {
        libraryManager.data.movieItems.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var isEmpty: Bool {
        rootItems.isEmpty && libraryManager.data.folders.isEmpty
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
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if !rootItems.isEmpty {
                                rootItemsSection
                            }
                            ForEach(libraryManager.data.folders) { folder in
                                NavigationLink {
                                    LibraryFolderDetailView(folderId: folder.id)
                                } label: {
                                    LibraryFolderRow(folder: folder)
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal)
                            }
                        }
                        .padding(.vertical)
                    }
                }
            }
            .navigationTitle("Film e Serie TV")
            .hoshiSwitchToMangaButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        DownloadedEpisodesView(kind: .moviesAndShows)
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
        }
        .tint(.white)
    }

    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in if !isPresented { selectedItem = nil } }
        )
    }

    private var rootItemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("I tuoi titoli")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(rootItems) { item in
                        Button {
                            selectedItem = mediaCardItem(for: item)
                        } label: {
                            libraryPosterCard(item)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                libraryManager.removeFromRoot(tmdbId: item.id, isMovie: item.isMovie)
                            } label: {
                                Label("Rimuovi dalla libreria", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal)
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

    @ViewBuilder
    private func libraryPosterCard(_ item: LibraryItem) -> some View {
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
            .frame(width: 110, height: 165)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)

            Text(item.title)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(1)
                .foregroundStyle(.white)
        }
        .frame(width: 110)
    }
}

#Preview {
    MoviesLibraryView()
}
