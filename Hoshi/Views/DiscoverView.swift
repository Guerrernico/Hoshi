//
//  DiscoverView.swift
//  Hoshi
//

import SwiftUI

struct DiscoverView: View {
    @State private var searchText = ""
    @State private var searchResults: [TMDBSearchResult] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 16)]

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                content
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Cerca anime, film o serie TV")
            .onSubmit(of: .search) { performSearch() }
            .onChange(of: searchText) { newValue in
                if newValue.isEmpty {
                    searchResults = []
                    errorMessage = nil
                }
            }
            .hoshiLeadingPlaceholderButton()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    PlaceholderIconButton(systemImage: "line.3.horizontal.decrease.circle", accessibilityLabel: "Filtri")
                }
            }
        }
        .tint(.white)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.white)
                Text("Ricerca in corso…")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
        } else if let errorMessage {
            ContentUnavailableCompat(
                systemImage: "exclamationmark.triangle",
                title: "Errore",
                message: errorMessage
            )
        } else if searchText.isEmpty {
            ContentUnavailableCompat(
                systemImage: "magnifyingglass",
                title: "Scopri anime, film e serie TV",
                message: "Cerca un titolo per iniziare: i risultati arrivano da TMDB."
            )
        } else if searchResults.isEmpty {
            ContentUnavailableCompat(
                systemImage: "questionmark.circle",
                title: "Nessun risultato",
                message: "Nessun film o serie TV trovato per \"\(searchText)\"."
            )
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(searchResults) { result in
                        SearchResultCard(result: result)
                    }
                }
                .padding()
            }
        }
    }

    private func performSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isLoading = true
        errorMessage = nil

        Task {
            do {
                let results = try await TMDBService.shared.searchMulti(query: trimmed)
                await MainActor.run {
                    self.searchResults = results
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }
}

#Preview {
    DiscoverView()
}
