//
//  MangaDiscoverView.swift
//  Hoshi
//
//  "Scopri" tab of the Manga/Comics section. For now, just the search bar —
//  same mechanism as Hoshi's own DiscoverView (type, hit search, fetch from
//  an external source, show results) but pointed at AniList for manga and
//  Comic Vine for fumetti instead of TMDB. AniList is checked first; Comic
//  Vine is only queried (and merged in) when AniList found nothing, so a
//  manga search doesn't come back polluted with Comic Vine's own (irrelevant)
//  hits for the same name. No filters/browse rows yet. Tapping a manga
//  result opens MangaDetailView; comics don't go anywhere yet — no detail
//  screen or modules for them (out of scope for now).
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
    @FocusState private var isSearchFieldFocused: Bool

    /// Own storage key — deliberately not DiscoverView's "recentSearches",
    /// which would mix anime/movie titles into this section's list (and vice
    /// versa).
    @AppStorage("gingaRecentSearches") private var recentSearchesData: Data = Data()
    @State private var selectedResult: GingaSearchResult?

    private var recentSearches: [String] {
        (try? JSONDecoder().decode([String].self, from: recentSearchesData)) ?? []
    }

    private var isShowingRecentSearches: Bool {
        isSearchFieldFocused && searchText.isEmpty && !recentSearches.isEmpty
    }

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
            // Reverted the custom principal-toolbar-title + ignoresSafeArea(.keyboard)
            // experiment that used to be here (meant to fix the toolbar
            // buttons getting displaced when the keyboard showed/hid): it
            // turned out to cause something far worse — content getting
            // permanently stuck at whichever size was true when this screen
            // first laid out, never updating again on rotation (black bars
            // down the sides or top/bottom depending on which way you
            // rotated first). Back to the plain, standard mechanism every
            // other screen in the app uses without issue.
            .navigationTitle("Scopri")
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
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedResult, let mangaId = selectedResult.mangaId {
                    MangaDetailView(mangaId: mangaId, title: selectedResult.title, coverURL: selectedResult.imageURL?.absoluteString, statusText: selectedResult.statusText)
                }
            }
        }
        .tint(.white)
    }

    /// `.navigationDestination(item:)` needs iOS 17; this bridges the same
    /// behavior down to Hoshi's iOS 16 deployment target — same pattern
    /// DiscoverView/AnimeLibraryView already use.
    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedResult != nil },
            set: { isPresented in if !isPresented { selectedResult = nil } }
        )
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("", text: $searchText, prompt: Text("Cerca manga o fumetti").foregroundColor(.gray))
                .foregroundStyle(.white)
                .submitLabel(.search)
                .focused($isSearchFieldFocused)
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

    private var clearRecentSearchesRow: some View {
        HStack {
            Spacer()
            Button("Cancella ricerche recenti") {
                clearRecentSearches()
            }
            .font(.caption)
            .foregroundStyle(HoshiPalette.uiAccent)
        }
    }

    private var recentSearchesList: some View {
        VStack(spacing: 0) {
            ForEach(Array(recentSearches.enumerated()), id: \.offset) { index, query in
                Button {
                    selectRecentSearch(query)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock")
                            .foregroundStyle(.gray)
                            .font(.system(size: 14))

                        Text(query)
                            .foregroundStyle(.white)
                            .font(.subheadline)
                            .lineLimit(1)

                        Spacer()

                        Button {
                            removeRecentSearch(at: index)
                        } label: {
                            Image(systemName: "xmark")
                                .foregroundStyle(.gray)
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < recentSearches.count - 1 {
                    Divider().background(Color.white.opacity(0.1))
                }
            }
        }
        .padding(.horizontal, 4)
        .background(Color.white.opacity(0.05))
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
            if isShowingRecentSearches {
                VStack(spacing: 12) {
                    clearRecentSearchesRow
                    recentSearchesList
                }
                .padding(.horizontal)
                .padding(.top, 8)
            } else {
                ContentUnavailableCompat(
                    systemImage: "magnifyingglass",
                    title: "Scopri manga e fumetti",
                    message: "Cerca un titolo per iniziare."
                )
                .padding(.top, 40)
            }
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
                            // Comics have nowhere to go yet — no detail
                            // screen, no comic modules (out of scope for
                            // now, see the file header).
                            .onTapGesture {
                                if result.kind == .manga { selectedResult = result }
                            }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// AniList is always searched first — `AniListService.searchManga`
    /// already scopes its results to manga/manhwa/manhua only (see that
    /// file), so any non-empty result here IS the answer and Comic Vine is
    /// never even queried. One source failing (AniList itself, or before it
    /// Jikan — see AniListService's header comment) still falls through to
    /// try Comic Vine, since at that point there's no way to know whether it
    /// was a manga.
    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil
        partialFailureMessage = nil

        Task {
            let manga: (items: [AniListMedia], error: String?)
            do { manga = (try await AniListService.shared.searchManga(query: trimmed), nil) }
            catch { manga = ([], error.localizedDescription) }

            if !manga.items.isEmpty {
                await MainActor.run {
                    self.results = manga.items.map(GingaSearchResult.init(manga:))
                    self.isSearching = false
                    self.addToRecentSearches(trimmed)
                }
                return
            }

            do {
                let comics = try await ComicVineService.shared.searchComics(query: trimmed)
                await MainActor.run {
                    self.results = comics.map(GingaSearchResult.init(comic:))
                    self.isSearching = false
                    if !comics.isEmpty {
                        self.addToRecentSearches(trimmed)
                    }
                    if let mangaError = manga.error {
                        self.partialFailureMessage = "AniList non raggiungibile (\(mangaError)) — risultati solo da Comic Vine."
                    }
                }
            } catch {
                // Results end up empty either way here (AniList already came
                // back with nothing, Comic Vine just failed too) — that means
                // partialFailureMessage would never actually render (it's
                // only shown alongside a non-empty results list), so this
                // always goes to searchErrorMessage instead, whichever
                // source(s) failed.
                await MainActor.run {
                    self.results = []
                    self.isSearching = false
                    if let mangaError = manga.error {
                        self.searchErrorMessage = "AniList: \(mangaError)\nComic Vine: \(error.localizedDescription)"
                    } else {
                        self.searchErrorMessage = "Comic Vine: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func selectRecentSearch(_ query: String) {
        searchText = query
        isSearchFieldFocused = false
        performSearch()
    }

    private func addToRecentSearches(_ query: String) {
        var updated = recentSearches
        updated.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        updated.insert(query, at: 0)
        if updated.count > 10 {
            updated = Array(updated.prefix(10))
        }
        recentSearchesData = (try? JSONEncoder().encode(updated)) ?? Data()
    }

    private func removeRecentSearch(at index: Int) {
        var updated = recentSearches
        guard index < updated.count else { return }
        updated.remove(at: index)
        recentSearchesData = (try? JSONEncoder().encode(updated)) ?? Data()
    }

    private func clearRecentSearches() {
        recentSearchesData = Data()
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
