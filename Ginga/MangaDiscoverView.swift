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
    /// Set when exactly one of the two sources failed but the other still
    /// returned something — shown as a small non-blocking note above the
    /// results instead of hiding a perfectly good half of them.
    @State private var partialFailureMessage: String?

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
            // A large title's expand/collapse is driven by ScrollView offset;
            // with this screen's sparse content there's rarely enough to
            // scroll, so the collapse could get stuck mid-transition when the
            // keyboard shows/hides — leaving the two toolbar buttons sitting
            // at the wrong height and out of reach. Inline sidesteps the
            // whole mechanism, matching every other non-hero screen in Hoshi.
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: searchText) { newValue in
                if newValue.isEmpty {
                    results = []
                    searchErrorMessage = nil
                    partialFailureMessage = nil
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
            VStack(spacing: 12) {
                if let partialFailureMessage {
                    Text(partialFailureMessage)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(results) { result in
                        GingaResultCard(result: result)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// Manga and comics are searched independently — one source failing
    /// (MyAnimeList's manga search proxies live to MAL per-request and can
    /// 504 on its own, unrelated to Comic Vine) must not wipe out whatever
    /// the other source found.
    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil
        partialFailureMessage = nil

        Task {
            async let mangaAttempt: (items: [MALMangaResult], error: String?) = {
                do { return (try await MyAnimeListService.shared.searchManga(query: trimmed), nil) }
                catch { return ([], error.localizedDescription) }
            }()
            async let comicsAttempt: (items: [ComicVineVolume], error: String?) = {
                do { return (try await ComicVineService.shared.searchComics(query: trimmed), nil) }
                catch { return ([], error.localizedDescription) }
            }()

            let manga = await mangaAttempt
            let comics = await comicsAttempt

            await MainActor.run {
                self.results = manga.items.map(GingaSearchResult.init(manga:)) + comics.items.map(GingaSearchResult.init(comic:))
                self.isSearching = false

                if let mangaError = manga.error, let comicsError = comics.error {
                    self.searchErrorMessage = "MyAnimeList: \(mangaError)\nComic Vine: \(comicsError)"
                } else if let mangaError = manga.error {
                    self.partialFailureMessage = "MyAnimeList non raggiungibile (\(mangaError)) — risultati solo da Comic Vine."
                } else if let comicsError = comics.error {
                    self.partialFailureMessage = "Comic Vine non raggiungibile (\(comicsError)) — risultati solo da MyAnimeList."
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
