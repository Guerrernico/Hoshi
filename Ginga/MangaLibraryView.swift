//
//  MangaLibraryView.swift
//  Hoshi
//
//  "Manga" tab of the Manga/Comics section — a flat saved list (see
//  MangaLibraryManager; no folders yet, unlike the Anime/Film libraries).
//

import SwiftUI

struct MangaLibraryView: View {
    @StateObject private var libraryManager = MangaLibraryManager.shared

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if libraryManager.items.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "book.closed",
                        title: "La tua libreria manga è vuota",
                        message: "I manga che salvi dalla ricerca compariranno qui."
                    )
                } else {
                    List {
                        ForEach(libraryManager.items.sorted { $0.dateAdded > $1.dateAdded }) { item in
                            NavigationLink {
                                MangaDetailView(mangaId: item.id, title: item.title, coverURL: item.coverURL, statusText: nil)
                            } label: {
                                MangaLibraryRow(item: item)
                            }
                            .listRowBackground(Color.clear)
                            .contextMenu {
                                Button(role: .destructive) {
                                    libraryManager.remove(id: item.id)
                                } label: {
                                    Label("Rimuovi dalla libreria", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("Manga")
            .hoshiSwitchToAnimeButton()
        }
        .tint(.white)
    }
}

private struct MangaLibraryRow: View {
    let item: MangaLibraryItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: item.coverURL.flatMap(URL.init(string:))) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: "book").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: 70, height: 105)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let totalChapters = item.totalChapters {
                    Text("\(totalChapters) capitoli")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    MangaLibraryView()
}
