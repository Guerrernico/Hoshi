//
//  MangaDiscoverView.swift
//  Hoshi
//
//  "Scopri" tab of the Manga/Comics section. For now, just the search bar —
//  same mechanism as Hoshi's own DiscoverView (type, hit search, fetch from
//  an external source, show results) but pointed at MyAnimeList (via Jikan)
//  for manga and Comic Vine for fumetti instead of TMDB. MyAnimeList is
//  checked first; Comic Vine is only queried (and merged in) when the title
//  isn't already a manga/manhwa/manhua there, so a manga search doesn't come
//  back polluted with Comic Vine's own (irrelevant) hits for the same name.
//  No recent searches/filters/browse rows yet, and no tap-to-detail — there's
//  no manga/comic detail screen to open yet either.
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
            // Applied to the whole screen, not just the ScrollView: the
            // search field sits at the very top, nowhere near where the
            // keyboard covers, so nothing here actually needs to shift for
            // it. Chaining this only on the ScrollView still let the
            // surrounding NavigationStack (nav bar and its toolbar buttons)
            // react to the keyboard's safe area on its own — visually
            // translating them — even after removing navigationTitle fixed
            // them being genuinely unreachable.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            // Deliberately NOT .navigationTitle: even under .inline display
            // mode, a registered navigation title still arms UIKit's
            // large-title-collapse tracking, which watches scroll offset and
            // (on this sparse, barely-scrollable screen) was getting stuck
            // mid-transition exactly when the keyboard showed/hid from the
            // search field — leaving the two toolbar buttons displaced
            // upward and unreachable once the keyboard dismissed. A plain
            // principal toolbar item renders the same inline-looking title
            // with none of that machinery attached.
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Scopri").font(.headline).foregroundStyle(.white)
                }
            }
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

    /// Manga/manhwa/manhua types Comic Vine's own search is skipped for
    /// entirely once MyAnimeList has claimed a title under one of them —
    /// Comic Vine is a general comics database and does catalog manga
    /// volumes too, but those hits are just noise once MAL already has the
    /// real thing.
    private static let mangaFamilyTypes: Set<String> = ["Manga", "Manhwa", "Manhua"]

    /// MyAnimeList is always searched first. If it turns out this title is a
    /// manga/manhwa/manhua, Comic Vine is never even queried — one source
    /// failing (MyAnimeList's manga search proxies live to MAL per-request
    /// and can 504 on its own) still falls through to try Comic Vine, since
    /// at that point there's no way to know whether it was a manga.
    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil
        partialFailureMessage = nil

        Task {
            let manga: (items: [MALMangaResult], error: String?)
            do { manga = (try await MyAnimeListService.shared.searchManga(query: trimmed), nil) }
            catch { manga = ([], error.localizedDescription) }

            let isMangaFamily = manga.items.contains { $0.type.map(Self.mangaFamilyTypes.contains) ?? false }
            if isMangaFamily {
                await MainActor.run {
                    self.results = manga.items.map(GingaSearchResult.init(manga:))
                    self.isSearching = false
                }
                return
            }

            do {
                let comics = try await ComicVineService.shared.searchComics(query: trimmed)
                await MainActor.run {
                    self.results = manga.items.map(GingaSearchResult.init(manga:)) + comics.map(GingaSearchResult.init(comic:))
                    self.isSearching = false
                    if let mangaError = manga.error {
                        self.partialFailureMessage = "MyAnimeList non raggiungibile (\(mangaError)) — risultati solo da Comic Vine."
                    }
                }
            } catch {
                await MainActor.run {
                    self.results = manga.items.map(GingaSearchResult.init(manga:))
                    self.isSearching = false
                    if let mangaError = manga.error {
                        self.searchErrorMessage = "MyAnimeList: \(mangaError)\nComic Vine: \(error.localizedDescription)"
                    } else {
                        self.partialFailureMessage = "Comic Vine non raggiungibile (\(error.localizedDescription)) — risultati solo da MyAnimeList."
                    }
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
