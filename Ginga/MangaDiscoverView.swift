//
//  MangaDiscoverView.swift
//  Hoshi
//
//  "Scopri" tab of the Manga/Comics section. For now, just the search bar —
//  same mechanism as Hoshi's own DiscoverView (type, hit search, fetch from
//  an external source, show results) but pointed at MyAnimeList (via Jikan)
//  for manga and Comic Vine for fumetti instead of TMDB, run in parallel and
//  merged into one list. No recent searches/filters/browse rows yet, and no
//  tap-to-detail — there's no manga/comic detail screen to open yet either.
//
//  Comic Vine results stay empty until ComicVineService.swift has a real API
//  key configured (see that file) — manga search works right away.
//

import SwiftUI

struct MangaDiscoverView: View {
    @State private var searchText = ""
    @State private var results: [GingaSearchResult] = []
    @State private var isSearching = false
    @State private var searchErrorMessage: String?

    private let gridColumns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 16)]

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        searchBar
                            .padding(.horizontal)
                            .padding(.top, 8)

                        resultsContent
                    }
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Scopri")
            .onChange(of: searchText) { newValue in
                if newValue.isEmpty {
                    results = []
                    searchErrorMessage = nil
                }
            }
            .hoshiSwitchToAnimeButton()
            .hoshiMangaModulesToolbarButton()
        }
        .tint(.white)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("", text: $searchText, prompt: Text("Cerca manga o fumetti").foregroundColor(.gray))
                .foregroundStyle(.white)
                .submitLabel(.search)
                .onSubmit { performSearch() }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.gray)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var resultsContent: some View {
        if isSearching {
            ProgressView()
                .tint(.white)
                .padding(.top, 40)
        } else if let searchErrorMessage {
            ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: searchErrorMessage)
                .padding(.top, 40)
        } else if searchText.isEmpty {
            ContentUnavailableCompat(
                systemImage: "magnifyingglass",
                title: "Scopri manga e fumetti",
                message: "Cerca un titolo per iniziare."
            )
            .padding(.top, 40)
        } else if results.isEmpty {
            ContentUnavailableCompat(
                systemImage: "questionmark.circle",
                title: "Nessun risultato",
                message: "Nessun manga o fumetto trovato per \"\(searchText)\"."
            )
            .padding(.top, 40)
        } else {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(results) { result in
                    GingaResultCard(result: result)
                }
            }
            .padding(.horizontal)
        }
    }

    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil

        Task {
            async let mangaTask = MyAnimeListService.shared.searchManga(query: trimmed)
            async let comicsTask = ComicVineService.shared.searchComics(query: trimmed)

            do {
                let (manga, comics) = try await (mangaTask, comicsTask)
                await MainActor.run {
                    self.results = manga.map(GingaSearchResult.init(manga:)) + comics.map(GingaSearchResult.init(comic:))
                    self.isSearching = false
                }
            } catch {
                await MainActor.run {
                    self.searchErrorMessage = error.localizedDescription
                    self.isSearching = false
                }
            }
        }
    }
}

private struct GingaResultCard: View {
    let result: GingaSearchResult

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: result.imageURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(2 / 3, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: result.kind == .manga ? "book" : "text.book.closed")
                            .foregroundStyle(.white.opacity(0.4))
                            .font(.system(size: 28))
                    }
                }
            }
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(result.title)
                .font(.caption)
                .fontWeight(.medium)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(.white)

            if let subtitle = result.subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
        }
    }
}

#Preview {
    MangaDiscoverView()
}
