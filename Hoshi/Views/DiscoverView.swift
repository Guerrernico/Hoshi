//
//  DiscoverView.swift
//  Hoshi
//

import SwiftUI

struct DiscoverView: View {
    @State private var searchText = ""
    @State private var searchResults: [MediaCardItem] = []
    @State private var isSearching = false
    @State private var searchErrorMessage: String?
    /// Pagination for the "Carica altri risultati" button. `activeSearchQuery`
    /// is the text that actually produced `searchResults` — the search field
    /// can be edited afterward without resubmitting, and loading more must
    /// keep continuing the query the visible results came from.
    @State private var activeSearchQuery = ""
    @State private var searchPage = 1
    @State private var searchHasMore = false
    @State private var isLoadingMoreResults = false
    @State private var filters = SearchFilterConfiguration()
    @State private var showingFilters = false
    @State private var showingModuleSearch = false
    @FocusState private var isSearchFieldFocused: Bool

    /// Most recent successful searches, newest first, capped at 10 — kept
    /// across launches via UserDefaults (same shape as LunaNew's own
    /// searchHistory: JSON-encoded [String] behind @AppStorage).
    @AppStorage("recentSearches") private var recentSearchesData: Data = Data()

    private var recentSearches: [String] {
        (try? JSONDecoder().decode([String].self, from: recentSearchesData)) ?? []
    }

    private var isShowingRecentSearches: Bool {
        isSearchFieldFocused && searchText.isEmpty && !recentSearches.isEmpty
    }

    @State private var heroItems: [MediaCardItem] = []
    @State private var nowPlayingMovies: [MediaCardItem] = []
    @State private var recentAnimeUpdates: [MediaCardItem] = []
    @State private var popularAnime: [MediaCardItem] = []
    @State private var popularMovies: [MediaCardItem] = []
    @State private var popularTVShows: [MediaCardItem] = []
    @State private var latestTrailers: [TrailerCardItem] = []
    @State private var trailerToPlay: TrailerCardItem?
    @State private var isLoadingBrowse = true
    @State private var browseErrorMessage: String?
    @State private var selectedItem: MediaCardItem?
    @State private var continueWatchingItems: [ContinueWatchingItem] = []
    @State private var continueWatchingTarget: ContinueWatchingSection.SearchTarget?

    @State private var isLoadingRandom = false
    @State private var randomErrorMessage: String?

    private let gridColumns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 16)]

    private var filteredSearchResults: [MediaCardItem] {
        filters.apply(to: searchResults)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ScrollView {
                    VStack(spacing: 20) {
                        if !heroItems.isEmpty {
                            HeroCarousel(items: heroItems) { selectedItem = $0 }
                        }

                        VStack(spacing: 12) {
                            if isShowingRecentSearches {
                                clearRecentSearchesRow
                            }

                            searchBar

                            if isShowingRecentSearches {
                                recentSearchesList
                            }

                            actionButtonsRow
                        }
                        .padding(.horizontal)

                        if !searchText.isEmpty {
                            searchResultsContent
                        } else {
                            browseContent
                        }
                    }
                    .padding(.bottom, 24)
                }
                .ignoresSafeArea(edges: .top)
            }
            .onChange(of: searchText) { newValue in
                if newValue.isEmpty {
                    searchResults = []
                    searchErrorMessage = nil
                    searchHasMore = false
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .hoshiSwitchToMangaButton()
            .hoshiModulesToolbarButton()
            .hoshiUpdatesToolbarButton()
            .task { await loadBrowseContentIfNeeded() }
            .task { await loadLatestTrailers() }
            .onAppear { refreshContinueWatching() }
            .onReceive(NotificationCenter.default.publisher(for: .progressDataDidUpdate)) { _ in
                refreshContinueWatching()
            }
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedItem {
                    MediaDetailView(item: selectedItem)
                }
            }
            .sheet(isPresented: $showingFilters) {
                SearchFiltersView(filters: $filters, onSearchViaModule: openModuleSearchAfterDismiss)
            }
            .sheet(isPresented: $showingModuleSearch) {
                ModuleCatalogSearchView { item in
                    showingModuleSearch = false
                    selectedItem = item
                }
            }
            .sheet(item: $continueWatchingTarget) { target in
                ModulesSearchResultsSheet(
                    mediaTitle: target.mediaTitle,
                    originalTitle: nil,
                    isMovie: target.isMovie,
                    selectedEpisode: target.selectedEpisode,
                    tmdbId: target.tmdbId
                )
            }
            .alert("Nessun titolo trovato", isPresented: isShowingRandomError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(randomErrorMessage ?? "Riprova.")
            }
            .fullScreenCover(item: $trailerToPlay) { trailer in
                TrailerPlayerView(videoKey: trailer.video.key)
            }
        }
        .tint(.white)
    }

    /// `.navigationDestination(item:)` needs iOS 17; this bridges the same
    /// behavior down to our iOS 16 deployment target.
    private var isShowingDetail: Binding<Bool> {
        Binding(
            get: { selectedItem != nil },
            set: { isPresented in
                if !isPresented { selectedItem = nil }
            }
        )
    }

    private var isShowingRandomError: Binding<Bool> {
        Binding(
            get: { randomErrorMessage != nil },
            set: { isPresented in
                if !isPresented { randomErrorMessage = nil }
            }
        )
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("", text: $searchText, prompt: Text("Cerca anime, film o serie TV").foregroundColor(.gray))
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

    private var actionButtonsRow: some View {
        HStack {
            filtersButton
            Spacer()
            randomButton
        }
    }

    private var filtersButton: some View {
        Button {
            showingFilters = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: filters.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                Text("Filtri")

                if filters.activeCount > 0 {
                    Text("\(filters.activeCount)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(HoshiPalette.uiAccent)
                        .clipShape(Capsule())
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HoshiPalette.uiAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(HoshiPalette.uiAccent.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private var randomButton: some View {
        Button {
            openRandomTitle()
        } label: {
            HStack(spacing: 6) {
                if isLoadingRandom {
                    ProgressView()
                        .tint(HoshiPalette.uiAccent)
                        .controlSize(.small)
                } else {
                    Image(systemName: "dice.fill")
                }
                Text("Casuale")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HoshiPalette.uiAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(HoshiPalette.uiAccent.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(isLoadingRandom)
        .accessibilityLabel("Apri un film o una serie TV a caso")
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        if isSearching {
            ProgressView()
                .tint(.white)
                .padding(.top, 40)
        } else if let searchErrorMessage {
            ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: searchErrorMessage)
                .padding(.top, 40)
        } else if searchResults.isEmpty {
            ContentUnavailableCompat(
                systemImage: "questionmark.circle",
                title: "Nessun risultato",
                message: "Nessun film o serie TV trovato per \"\(searchText)\"."
            )
            .padding(.top, 40)
        } else if filteredSearchResults.isEmpty {
            VStack(spacing: 16) {
                ContentUnavailableCompat(
                    systemImage: "line.3.horizontal.decrease.circle",
                    title: "Nessun risultato con questi filtri",
                    message: "Prova a modificare i filtri applicati."
                )
                loadMoreResultsButton
            }
            .padding(.top, 40)
        } else {
            VStack(spacing: 20) {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(filteredSearchResults) { item in
                        SearchResultCard(item: item)
                            .onTapGesture { selectedItem = item }
                    }
                }
                .padding(.horizontal)

                loadMoreResultsButton
            }
        }
    }

    @ViewBuilder
    private var loadMoreResultsButton: some View {
        if searchHasMore {
            Button {
                loadMoreResults()
            } label: {
                HStack(spacing: 8) {
                    if isLoadingMoreResults {
                        ProgressView()
                            .tint(HoshiPalette.uiAccent)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle")
                    }
                    Text("Carica altri risultati")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(HoshiPalette.uiAccent)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(HoshiPalette.uiAccent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(isLoadingMoreResults)
        }
    }

    @ViewBuilder
    private var browseContent: some View {
        if isLoadingBrowse {
            ProgressView()
                .tint(.white)
                .padding(.top, 40)
        } else if let browseErrorMessage {
            ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: browseErrorMessage)
                .padding(.top, 40)
        } else {
            VStack(spacing: 28) {
                if !continueWatchingItems.isEmpty {
                    ContinueWatchingSection(
                        items: continueWatchingItems,
                        onSelect: { continueWatchingTarget = $0 },
                        onShowDetails: { selectedItem = $0 }
                    )
                }
                MediaRow(title: "Ultime uscite al cinema", items: nowPlayingMovies) { selectedItem = $0 }
                MediaRow(title: "Ultime uscite anime", items: recentAnimeUpdates) { selectedItem = $0 }
                TrailerRow(title: "Ultimi trailer", items: latestTrailers) { trailerToPlay = $0 }
                MediaRow(title: "Anime popolari", items: popularAnime) { selectedItem = $0 }
                MediaRow(title: "Film popolari", items: popularMovies) { selectedItem = $0 }
                MediaRow(title: "Serie TV popolari", items: popularTVShows) { selectedItem = $0 }
            }
        }
    }

    /// Called by SearchFiltersView right after it dismisses itself — a short
    /// delay before presenting the next sheet avoids the two presentations
    /// overlapping (same pattern ModulesSearchResultsSheet uses before its
    /// own play confirmation alert).
    private func openModuleSearchAfterDismiss() {
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await MainActor.run { showingModuleSearch = true }
        }
    }

    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil

        Task {
            do {
                let page = try await TMDBService.shared.searchMultiPage(query: trimmed, page: 1)
                await MainActor.run {
                    self.searchResults = page.items
                    self.activeSearchQuery = trimmed
                    self.searchPage = 1
                    self.searchHasMore = page.hasMore
                    self.isSearching = false
                    if !page.items.isEmpty {
                        self.addToRecentSearches(trimmed)
                    }
                }
            } catch {
                await MainActor.run {
                    self.searchErrorMessage = error.localizedDescription
                    self.searchHasMore = false
                    self.isSearching = false
                }
            }
        }
    }

    /// Appends the next page of the query that produced the current results.
    /// A failed fetch just stops the spinner — the button stays, so it can be
    /// tapped again — and a result that lands after a newer search has
    /// already replaced the list is dropped rather than mixed into it.
    private func loadMoreResults() {
        guard searchHasMore, !isLoadingMoreResults else { return }

        let query = activeSearchQuery
        let nextPage = searchPage + 1
        isLoadingMoreResults = true

        Task {
            do {
                let page = try await TMDBService.shared.searchMultiPage(query: query, page: nextPage)
                await MainActor.run {
                    defer { self.isLoadingMoreResults = false }
                    guard query == self.activeSearchQuery else { return }

                    // Movie and TV ids come from separate TMDB id spaces, so
                    // the same number can legitimately appear as both.
                    let existing = Set(self.searchResults.map { "\($0.mediaType)-\($0.id)" })
                    self.searchResults.append(contentsOf: page.items.filter { !existing.contains("\($0.mediaType)-\($0.id)") })
                    self.searchPage = nextPage
                    self.searchHasMore = page.hasMore
                }
            } catch {
                await MainActor.run { self.isLoadingMoreResults = false }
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

    private func refreshContinueWatching() {
        continueWatchingItems = ProgressManager.shared.getContinueWatchingItems()
    }

    private func loadBrowseContentIfNeeded() async {
        guard heroItems.isEmpty else { return }

        do {
            async let trending = TMDBService.shared.trendingThisWeek()
            async let nowPlaying = TMDBService.shared.nowPlayingMovies()
            async let recentAnime = TMDBService.shared.recentlyUpdatedAnime()
            async let anime = TMDBService.shared.popularAnime()
            async let movies = TMDBService.shared.popularMovies()
            async let tvShows = TMDBService.shared.popularTVShows()

            let results = try await (trending, nowPlaying, recentAnime, anime, movies, tvShows)

            await MainActor.run {
                self.heroItems = Array(results.0.prefix(10))
                self.nowPlayingMovies = results.1
                self.recentAnimeUpdates = results.2
                self.popularAnime = results.3
                self.popularMovies = results.4
                self.popularTVShows = results.5
                self.isLoadingBrowse = false
            }
        } catch {
            await MainActor.run {
                self.browseErrorMessage = error.localizedDescription
                self.isLoadingBrowse = false
            }
        }
    }

    /// Independent of loadBrowseContentIfNeeded() — TMDB has no single
    /// "latest trailers" endpoint, so this fans out across several titles
    /// to find theirs (see TMDBService.latestTrailers()); a slow run just
    /// means the row appears a moment later, never blocking the rest of
    /// the screen.
    private func loadLatestTrailers() async {
        latestTrailers = await TMDBService.shared.latestTrailers()
    }

    private func openRandomTitle() {
        guard !isLoadingRandom else { return }

        isLoadingRandom = true
        randomErrorMessage = nil

        Task {
            do {
                let random = try await TMDBService.shared.randomTitle(matching: filters)
                await MainActor.run {
                    if let random {
                        self.selectedItem = random
                    } else if self.filters.isActive {
                        self.randomErrorMessage = "Non è stato trovato nulla che rispetti i parametri."
                    } else {
                        self.randomErrorMessage = "Nessun titolo disponibile al momento."
                    }
                    self.isLoadingRandom = false
                }
            } catch {
                await MainActor.run {
                    self.randomErrorMessage = error.localizedDescription
                    self.isLoadingRandom = false
                }
            }
        }
    }
}

#Preview {
    DiscoverView()
}
