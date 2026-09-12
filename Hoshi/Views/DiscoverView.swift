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

    @State private var heroItems: [MediaCardItem] = []
    @State private var nowPlayingMovies: [MediaCardItem] = []
    @State private var popularAnime: [MediaCardItem] = []
    @State private var popularMovies: [MediaCardItem] = []
    @State private var popularTVShows: [MediaCardItem] = []
    @State private var isLoadingBrowse = true
    @State private var browseErrorMessage: String?
    @State private var selectedItem: MediaCardItem?

    private let gridColumns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 16)]

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                ScrollView {
                    VStack(spacing: 20) {
                        if !heroItems.isEmpty {
                            HeroCarousel(items: heroItems) { selectedItem = $0 }
                        }

                        searchBar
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
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .hoshiLeadingPlaceholderButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    PlaceholderIconButton(systemImage: "line.3.horizontal.decrease.circle", accessibilityLabel: "Filtri")
                }
            }
            .task { await loadBrowseContentIfNeeded() }
            .navigationDestination(isPresented: isShowingDetail) {
                if let selectedItem {
                    MediaDetailView(item: selectedItem)
                }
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

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("", text: $searchText, prompt: Text("Cerca anime, film o serie TV").foregroundColor(.gray))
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
        } else {
            LazyVGrid(columns: gridColumns, spacing: 16) {
                ForEach(searchResults) { item in
                    SearchResultCard(item: item)
                        .onTapGesture { selectedItem = item }
                }
            }
            .padding(.horizontal)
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
                MediaRow(title: "Ultime uscite al cinema", items: nowPlayingMovies) { selectedItem = $0 }
                MediaRow(title: "Anime popolari", items: popularAnime) { selectedItem = $0 }
                MediaRow(title: "Film popolari", items: popularMovies) { selectedItem = $0 }
                MediaRow(title: "Serie TV popolari", items: popularTVShows) { selectedItem = $0 }
            }
        }
    }

    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchErrorMessage = nil

        Task {
            do {
                let results = try await TMDBService.shared.searchMulti(query: trimmed)
                await MainActor.run {
                    self.searchResults = results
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

    private func loadBrowseContentIfNeeded() async {
        guard heroItems.isEmpty else { return }

        do {
            async let trending = TMDBService.shared.trendingThisWeek()
            async let nowPlaying = TMDBService.shared.nowPlayingMovies()
            async let anime = TMDBService.shared.popularAnime()
            async let movies = TMDBService.shared.popularMovies()
            async let tvShows = TMDBService.shared.popularTVShows()

            let results = try await (trending, nowPlaying, anime, movies, tvShows)

            await MainActor.run {
                self.heroItems = Array(results.0.prefix(10))
                self.nowPlayingMovies = results.1
                self.popularAnime = results.2
                self.popularMovies = results.3
                self.popularTVShows = results.4
                self.isLoadingBrowse = false
            }
        } catch {
            await MainActor.run {
                self.browseErrorMessage = error.localizedDescription
                self.isLoadingBrowse = false
            }
        }
    }
}

#Preview {
    DiscoverView()
}
