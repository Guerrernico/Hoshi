//
//  MangaDiscoverView.swift
//  Hoshi
//
//  "Scopri" tab of the Manga/Comics section. For now, just the search bar —
//  same mechanism as Hoshi's own DiscoverView (type, hit search, fetch from
//  an external source, show results) but pointed at AniList or Comic Vine
//  instead of TMDB — a segmented filter below the search bar picks which one
//  explicitly (previously AniList always ran first and Comic Vine was just
//  the fallback when it found nothing; asked to make that an explicit choice
//  instead, since a title Comic Vine has can still be worth searching for
//  even when AniList also happens to have something under a similar name).
//  No browse rows yet. Tapping any result opens GingaDetailView — no comic
//  module works yet (see MangaServiceManager's header comment), so a
//  comic's own chapter list will just come back empty until one does.
//
//  Comic Vine results stay empty until ComicVineService.swift has a real API
//  key configured (see that file) — AniList search works right away.
//

import SwiftUI

enum GingaSearchSource: String, CaseIterable {
    case aniList = "AniList"
    case comicVine = "Comic Vine"
}

struct MangaDiscoverView: View {
    @State private var searchText = ""
    @State private var searchSource: GingaSearchSource = .aniList
    @State private var results: [GingaSearchResult] = []
    @State private var isSearching = false
    @State private var searchErrorMessage: String?
    @FocusState private var isSearchFieldFocused: Bool

    /// Pagination for the "Carica altri risultati" button. The query/source
    /// that actually produced `results` are tracked separately from
    /// `searchText`/`searchSource` — both can be edited afterward without
    /// resubmitting, and loading more has to keep continuing the search the
    /// visible results came from.
    @State private var activeQuery = ""
    @State private var activeSource: GingaSearchSource = .aniList
    @State private var resultsPage = 1
    @State private var hasMoreResults = false
    @State private var isLoadingMoreResults = false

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

                        sourcePicker
                            .padding(.horizontal)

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
                    hasMoreResults = false
                }
            }
            .onChange(of: searchSource) { _ in
                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    performSearch()
                } else {
                    results = []
                    searchErrorMessage = nil
                    hasMoreResults = false
                }
            }
            .hoshiSwitchToAnimeButton()
            .hoshiMangaModulesToolbarButton()
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedResult {
                    GingaDetailView(
                        itemId: selectedResult.contentId,
                        title: selectedResult.title,
                        coverURL: selectedResult.imageURL?.absoluteString,
                        statusText: selectedResult.statusText,
                        kind: selectedResult.kind == .manga ? .manga : .comic
                    )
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

    private var sourcePicker: some View {
        Picker("Fonte", selection: $searchSource) {
            ForEach(GingaSearchSource.allCases, id: \.self) { source in
                Text(source.rawValue).tag(source)
            }
        }
        .pickerStyle(.segmented)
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
                message: "Nessun risultato trovato per \"\(searchText)\" su \(searchSource.rawValue)."
            )
            .padding(.top, 40)
        } else {
            VStack(spacing: 20) {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(results) { result in
                        GingaResultCard(result: result)
                            .onTapGesture { selectedResult = result }
                    }
                }
                .padding(.horizontal)

                loadMoreResultsButton
            }
        }
    }

    @ViewBuilder
    private var loadMoreResultsButton: some View {
        if hasMoreResults {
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

    /// Searches whichever source `sourcePicker` has selected — explicit,
    /// not the automatic AniList-first-Comic-Vine-as-fallback this used to
    /// do: a title Comic Vine has can still be worth searching for even
    /// when AniList also happens to have something under a similar name, so
    /// letting AniList silently win whenever it found anything at all
    /// wasn't actually what was wanted.
    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil
        hasMoreResults = false

        let source = searchSource
        activeQuery = trimmed
        activeSource = source

        Task {
            do {
                let page = try await fetchPage(query: trimmed, source: source, page: 1)
                await MainActor.run {
                    self.results = page.results
                    self.resultsPage = 1
                    self.hasMoreResults = page.hasMore
                    self.isSearching = false
                    if !page.results.isEmpty { self.addToRecentSearches(trimmed) }
                }
            } catch {
                await MainActor.run {
                    self.results = []
                    self.isSearching = false
                    self.searchErrorMessage = "\(source.rawValue): \(error.localizedDescription)"
                }
            }
        }
    }

    private func fetchPage(query: String, source: GingaSearchSource, page: Int) async throws -> (results: [GingaSearchResult], hasMore: Bool) {
        switch source {
        case .aniList:
            let response = try await AniListService.shared.searchManga(query: query, page: page)
            return (response.items.map(GingaSearchResult.init(manga:)), response.hasMore)
        case .comicVine:
            let response = try await ComicVineService.shared.searchComics(query: query, page: page)
            return (response.items.map(GingaSearchResult.init(comic:)), response.hasMore)
        }
    }

    /// Appends the next page of whichever search produced the current
    /// results. A failed fetch just stops the spinner (the button stays, so
    /// it can be tapped again), and a page that lands after a newer search
    /// has already replaced the list is dropped rather than mixed into it.
    private func loadMoreResults() {
        guard hasMoreResults, !isLoadingMoreResults else { return }

        let query = activeQuery
        let source = activeSource
        let nextPage = resultsPage + 1
        isLoadingMoreResults = true

        Task {
            do {
                let page = try await fetchPage(query: query, source: source, page: nextPage)
                await MainActor.run {
                    defer { self.isLoadingMoreResults = false }
                    guard query == self.activeQuery, source == self.activeSource else { return }

                    let existing = Set(self.results.map(\.id))
                    self.results.append(contentsOf: page.results.filter { !existing.contains($0.id) })
                    self.resultsPage = nextPage
                    self.hasMoreResults = page.hasMore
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
