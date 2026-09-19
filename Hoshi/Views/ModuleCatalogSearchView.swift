//
//  ModuleCatalogSearchView.swift
//  Hoshi
//
//  Lets the user search a chosen module's own catalog directly instead of
//  going through TMDB — the same "service search mode" LunaNew's SearchView
//  has. Unlike LunaNew, a module result here isn't a dead end: tapping one
//  offers a choice — save it straight to the library exactly as the module
//  reports it (no TMDB involved at all, see LibraryItem.moduleSource), or
//  look its title up on TMDB (reusing AlgorithmManager's similarity scoring,
//  the same one ModulesSearchResultsSheet uses in the opposite direction) to
//  open the normal MediaDetailView instead. The direct-save path exists
//  because TMDB's own data is sometimes just wrong for a module's title —
//  e.g. reporting a single-episode season for a show that actually has 51 —
//  in which case matching it to TMDB at all defeats the point.
//

import SwiftUI

struct ModuleCatalogSearchView: View {
    var onSelectMedia: (MediaCardItem) -> Void

    @StateObject private var serviceManager = ServiceManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedService: Service?
    @State private var searchText = ""
    @State private var isSearchingModule = false
    @State private var hasSearchedModule = false
    @State private var moduleResults: [SearchItem] = []

    @State private var actionsResult: SearchItem?
    @State private var pendingLibraryItem: LibraryItem?

    @State private var resolvingResult: SearchItem?
    @State private var isResolvingTMDB = false
    @State private var tmdbCandidates: [MediaCardItem] = []

    private let gridColumns = [GridItem(.adaptive(minimum: 100, maximum: 140), spacing: 16)]

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if resolvingResult != nil {
                    tmdbMatchContent
                } else {
                    moduleSearchContent
                }
            }
            .navigationTitle(resolvingResult != nil ? "Conferma titolo" : "Cerca in un modulo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if resolvingResult != nil {
                        Button("Indietro") { resetResolution() }
                            .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .onAppear {
            if selectedService == nil {
                selectedService = serviceManager.activeServices.first
            }
        }
        .confirmationDialog(
            actionsResult?.title ?? "",
            isPresented: isShowingResultActions,
            titleVisibility: .visible
        ) {
            Button("Aggiungi alla libreria (Serie/Anime)") {
                if let result = actionsResult { saveDirectlyToLibrary(result, isMovie: false) }
            }
            Button("Aggiungi alla libreria (Film)") {
                if let result = actionsResult { saveDirectlyToLibrary(result, isMovie: true) }
            }
            Button("Cerca su TMDB") {
                if let result = actionsResult { beginResolution(for: result) }
            }
            Button("Annulla", role: .cancel) { actionsResult = nil }
        }
        .sheet(item: $pendingLibraryItem) { item in
            AddToLibrarySheet(item: item)
        }
    }

    private var isShowingResultActions: Binding<Bool> {
        Binding(
            get: { actionsResult != nil && resolvingResult == nil },
            set: { isPresented in if !isPresented { actionsResult = nil } }
        )
    }

    /// Builds a LibraryItem straight from the module's own search result —
    /// no TMDB lookup at all — and opens the normal folder-picker sheet to
    /// save it, exactly like tapping "+" on a TMDB-backed title would.
    private func saveDirectlyToLibrary(_ result: SearchItem, isMovie: Bool) {
        guard let service = selectedService else { return }
        actionsResult = nil

        let source = ModuleLibrarySource(
            serviceId: service.id,
            sourceName: service.metadata.sourceName,
            href: result.href,
            posterURL: result.imageUrl
        )
        pendingLibraryItem = LibraryItem(
            id: LibraryItem.syntheticModuleId(serviceId: service.id, href: result.href),
            title: result.title,
            posterPath: nil,
            isMovie: isMovie,
            moduleSource: source
        )
    }

    // MARK: - Module search screen

    @ViewBuilder
    private var moduleSearchContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                serviceMenu
                searchBar

                if serviceManager.activeServices.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "puzzlepiece.extension",
                        title: "Nessun modulo attivo",
                        message: "Attiva un modulo dalla schermata Moduli per cercare direttamente nel suo catalogo."
                    )
                    .padding(.top, 40)
                } else if isSearchingModule {
                    ProgressView().tint(.white).padding(.top, 40)
                } else if hasSearchedModule && moduleResults.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "questionmark.circle",
                        title: "Nessun risultato",
                        message: "Nessun titolo trovato per \"\(searchText)\" in \(selectedService?.metadata.sourceName ?? "questo modulo")."
                    )
                    .padding(.top, 40)
                } else if !moduleResults.isEmpty {
                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(moduleResults) { result in
                            ModuleSearchResultCard(result: result)
                                .onTapGesture { actionsResult = result }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical)
        }
    }

    private var serviceMenu: some View {
        Menu {
            ForEach(serviceManager.activeServices) { service in
                Button {
                    selectedService = service
                    moduleResults = []
                    hasSearchedModule = false
                } label: {
                    Label(service.metadata.sourceName, systemImage: selectedService?.id == service.id ? "checkmark" : "puzzlepiece.extension")
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "puzzlepiece.extension.fill")
                Text(selectedService?.metadata.sourceName ?? "Scegli un modulo")
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .disabled(serviceManager.activeServices.isEmpty)
        .padding(.horizontal)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)

            TextField("", text: $searchText, prompt: Text("Cerca nel catalogo del modulo").foregroundColor(.gray))
                .foregroundStyle(.white)
                .submitLabel(.search)
                .onSubmit { performModuleSearch() }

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
        .padding(.horizontal)
    }

    private func performModuleSearch() {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let service = selectedService else { return }

        isSearchingModule = true
        hasSearchedModule = false

        Task {
            let results = await serviceManager.searchInService(service: service, query: trimmed)
            await MainActor.run {
                self.moduleResults = results
                self.isSearchingModule = false
                self.hasSearchedModule = true
            }
        }
    }

    // MARK: - TMDB resolution screen

    private func beginResolution(for result: SearchItem) {
        resolvingResult = result
        tmdbCandidates = []
        isResolvingTMDB = true

        Task {
            let matches = (try? await TMDBService.shared.searchMulti(query: result.title)) ?? []
            let ranked = matches.sorted {
                AlgorithmManager.shared.calculateSimilarity(original: result.title, result: $0.title)
                    > AlgorithmManager.shared.calculateSimilarity(original: result.title, result: $1.title)
            }
            await MainActor.run {
                self.tmdbCandidates = ranked
                self.isResolvingTMDB = false
            }
        }
    }

    private func resetResolution() {
        resolvingResult = nil
        tmdbCandidates = []
        isResolvingTMDB = false
        actionsResult = nil
    }

    @ViewBuilder
    private var tmdbMatchContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let resolvingResult {
                    Text("Risultati TMDB per \"\(resolvingResult.title)\"")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                }

                if isResolvingTMDB {
                    ProgressView().tint(.white).padding(.top, 40)
                } else if tmdbCandidates.isEmpty {
                    ContentUnavailableCompat(
                        systemImage: "exclamationmark.triangle",
                        title: "Nessuna corrispondenza su TMDB",
                        message: "Questo titolo non è stato trovato su TMDB: senza una corrispondenza non può essere salvato nella libreria né aperto nella scheda informazioni."
                    )
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(tmdbCandidates) { item in
                            SearchResultCard(item: item)
                                .onTapGesture { onSelectMedia(item) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

private struct ModuleSearchResultCard: View {
    let result: SearchItem

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: URL(string: result.imageUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(2 / 3, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "photo")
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
                .frame(height: 34)
                .foregroundStyle(.white)
        }
    }
}
