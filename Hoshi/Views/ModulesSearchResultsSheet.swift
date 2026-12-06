//
//  ModulesSearchResultsSheet.swift
//  Hoshi
//
//  Adapted from LunaNew's ModulesSearchResultsSheet — this is the sheet the
//  user asked for: tapping "Riproduci" or an episode opens this, it searches
//  every active module for the title, and picking a result fetches its
//  episodes/stream and plays it.
//
//  Differences from LunaNew: KFImage → AsyncImage, .adaptiveConfirmationDialog
//  → .confirmationDialog, .applyLiquidGlassBackground → .ultraThinMaterial,
//  and the final playback step opens Hoshi's own HoshiVideoPlayerView (see
//  Hoshi/Player/) — a custom SwiftUI player ported from Shirox's — instead
//  of LunaNew's mpv engine or an external player.
//

import SwiftUI

@MainActor
final class ModulesSearchResultsViewModel: ObservableObject {
    @Published var moduleResults: [UUID: [SearchItem]] = [:]
    @Published var isSearching = true
    @Published var searchedServices: Set<UUID> = []
    @Published var failedServices: Set<UUID> = []
    @Published var totalServicesCount = 0

    @Published var isFetchingStreams = false
    @Published var currentFetchingTitle = ""
    @Published var streamFetchProgress = ""
    @Published var streamOptions: [StreamOption] = []
    @Published var streamError: String?
    @Published var showingStreamError = false
    @Published var showingStreamMenu = false

    @Published var selectedResult: SearchItem?
    @Published var showingPlayAlert = false
    @Published var expandedServices: Set<UUID> = []
    @Published var highQualityThreshold: Double = 0.9

    @Published var showingSeasonPicker = false
    @Published var showingEpisodePicker = false
    @Published var availableSeasons: [[EpisodeLink]] = []
    @Published var selectedSeasonIndex = 0
    @Published var pendingEpisodes: [EpisodeLink] = []

    @Published var showingTitleEditor = false
    @Published var customSearchTitle = ""

    var pendingSubtitles: [String]?
    var pendingService: Service?
    var pendingJSController: JSController?
    /// The href that produced `streamOptions`, so picking one from the server menu can
    /// still record which module page it came from (for the player's "refetch" recovery).
    var pendingHref: String = ""

    func resetPickerState() {
        availableSeasons = []
        pendingEpisodes = []
        pendingJSController = nil
        selectedSeasonIndex = 0
        isFetchingStreams = false
    }

    func resetStreamState() {
        isFetchingStreams = false
        showingStreamMenu = false
        pendingSubtitles = nil
        pendingService = nil
    }
}

struct ModulesSearchResultsSheet: View {
    let mediaTitle: String
    let originalTitle: String?
    let isMovie: Bool
    let selectedEpisode: TMDBEpisode?
    let tmdbId: Int
    /// When true, picking a stream enqueues it in DownloadManager instead of
    /// opening HoshiVideoPlayerView — same search/resolve flow either way,
    /// only the very last step differs. `posterPath` is only used to show a
    /// cover in the Scaricati list, so it's optional/unused in play mode.
    var downloadMode: Bool = false
    var posterPath: String? = nil
    /// This show's real TMDB seasons expanded through CustomSeasonManager's
    /// own splits, in order — empty only for a movie or a show with no
    /// seasons at all, in which case moduleEpisode(for:)/nextRealEpisode(after:)
    /// below are both no-ops. See those two functions for why a module
    /// needs this translation.
    var seasonTiles: [DisplaySeason] = []
    /// Called (instead of just silently closing the player) when
    /// `.next` finds the current module page exhausted but `seasonTiles`
    /// says a next real TMDB season exists — there's no way to guess a
    /// module href for a season that's a completely separate catalog
    /// entry on the site, so this asks the presenter to open a fresh
    /// module search for it, the same as if the user had tapped play on
    /// its first episode. `nil` (the default) preserves the old
    /// behavior — just closing — for every call site that doesn't pass
    /// this (download mode, movies, anything presented without it).
    var onNeedsNextSeasonSearch: (((season: Int, episode: Int)) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ModulesSearchResultsViewModel()
    @StateObject private var serviceManager = ServiceManager.shared
    @StateObject private var algorithmManager = AlgorithmManager.shared

    /// Drives the fullScreenCover that presents HoshiVideoPlayerView. Only ever set once per
    /// playback attempt — the player then owns episode-to-episode advancement internally via
    /// `resolveStream`, so this never gets reassigned mid-playback (that would tear the whole
    /// player down and rebuild it, per SwiftUI's `.fullScreenCover(item:)` semantics).
    @State private var activePlayback: HoshiPlaybackRequest?

    /// Kept around so `resolveStream` can fetch the next episode (or refetch the current one)
    /// from the very same module session, without re-searching from scratch.
    @State private var moduleJSController: JSController?
    @State private var moduleService: Service?
    @State private var moduleSeasons: [[EpisodeLink]] = []
    @State private var moduleCurrentHref: String = ""
    /// The real TMDB (season, episode) of whatever's currently playing —
    /// unlike the module's own numbering, this is what ProgressManager/
    /// DownloadManager/the episode list's watched state are keyed by, and
    /// what resolveStream(.next) advances in directly (see its own
    /// comment for why mapping through the module's numbering broke for
    /// anything past the first season).
    @State private var currentRealSeason: Int = 1
    @State private var currentRealEpisode: Int = 1

    /// What to actually search modules with for `selectedEpisode` — its own
    /// real numbers when this show has no manual season split covering it
    /// (seasonTiles empty, or the episode just isn't in any of them), the
    /// translated ones otherwise. See moduleEpisode(for:) below.
    private var moduleSearchTarget: (season: Int, episode: Int)? {
        guard let episode = selectedEpisode else { return nil }
        return moduleEpisode(for: (season: episode.seasonNumber, episode: episode.episodeNumber))
    }

    private var displayTitle: String {
        if let target = moduleSearchTarget {
            return "\(mediaTitle) S\(target.season)E\(target.episode)"
        }
        return mediaTitle
    }

    private var episodeSeasonInfo: String {
        guard let target = moduleSearchTarget else { return "" }
        return "S\(target.season)E\(target.episode)"
    }

    /// Locates which tile of `seasonTiles` `real` belongs to, and the
    /// 1-based position of that episode within that tile's own run —
    /// tries `episodeRange` directly first (correct whenever TMDB resets
    /// episode_number to 1 each season, true for the overwhelming
    /// majority of shows), then falls back to treating `real.episode` as
    /// a number that keeps counting up with no reset across every
    /// earlier real season at all — confirmed true for some long-running
    /// anime on TMDB (One Piece, Naruto: season 2 starts at episode 62,
    /// not 1) — by offsetting it with the cumulative width of every tile
    /// before `real.season`'s own. `episodeRange`'s *width* (episode
    /// count) is always correct either way, since that comes straight
    /// from TMDB's own episode_count — only its absolute lower/upper
    /// bound is unreliable for such shows.
    private func locateTile(for real: (season: Int, episode: Int)) -> (index: Int, position: Int)? {
        if let directIndex = seasonTiles.firstIndex(where: {
            $0.realSeasonNumber == real.season && $0.episodeRange.contains(real.episode)
        }) {
            let tile = seasonTiles[directIndex]
            return (directIndex, real.episode - tile.episodeRange.lowerBound + 1)
        }

        guard seasonTiles.contains(where: { $0.realSeasonNumber == real.season }) else { return nil }
        var cumulative = 0
        for (i, tile) in seasonTiles.enumerated() {
            let width = tile.episodeRange.upperBound - tile.episodeRange.lowerBound + 1
            if tile.realSeasonNumber == real.season {
                let position = real.episode - cumulative
                if position >= 1 && position <= width {
                    return (i, position)
                }
            }
            cumulative += width
        }
        return nil
    }

    /// Translates a real TMDB (season, episode) into the numbering a
    /// module itself actually uses, per `seasonTiles` — a module almost
    /// always numbers its own seasons the same way a manual split
    /// recreates (one entry per real broadcast cour), so once episode 13
    /// of a 24-episode TMDB season has been split into "Stagione 2"
    /// starting there, it needs searching as that module's own S2E1, not
    /// TMDB's S1E13. Returns `real` unchanged whenever `seasonTiles`
    /// doesn't cover it (every call site that doesn't pass seasonTiles at
    /// all, the overwhelming majority, included).
    private func moduleEpisode(for real: (season: Int, episode: Int)) -> (season: Int, episode: Int) {
        guard let located = locateTile(for: real) else { return real }
        return (season: located.index + 1, episode: located.position)
    }

    /// The real episode that logically comes after `real`, purely in
    /// TMDB's own numbering, using `seasonTiles` to know when one
    /// (display) season's range ends and the next begins — same episode
    /// if there's room left in the current tile, otherwise the first
    /// episode of the next tile, or `nil` if `real` is the very last
    /// episode this show's tiles know about. Used by resolveStream(.next)
    /// to decide what "next" even means before trying to find it on the
    /// module, and to keep currentRealSeason/currentRealEpisode (and so
    /// ProgressManager/DownloadManager) correct regardless of how the
    /// module itself numbers things.
    private func nextRealEpisode(after real: (season: Int, episode: Int)) -> (season: Int, episode: Int)? {
        guard let located = locateTile(for: real) else { return nil }
        let tile = seasonTiles[located.index]
        let width = tile.episodeRange.upperBound - tile.episodeRange.lowerBound + 1
        if located.position < width {
            return (season: real.season, episode: real.episode + 1)
        }
        guard seasonTiles.indices.contains(located.index + 1) else { return nil }
        let nextTile = seasonTiles[located.index + 1]
        // Not nextTile.episodeRange.lowerBound directly — that's only
        // right when the next season resets its own numbering. Deriving
        // it as "right after this season's last absolute episode"
        // instead is correct either way.
        let nextSeasonStart = real.episode - located.position + 1 + width
        return (season: nextTile.realSeasonNumber, episode: nextSeasonStart)
    }

    private var mediaTypeText: String { isMovie ? "Film" : "Serie TV" }
    private var mediaTypeColor: Color { isMovie ? .purple : .green }

    private var searchStatusText: String {
        viewModel.isSearching
        ? "Ricerca... (\(viewModel.searchedServices.count)/\(viewModel.totalServicesCount))"
        : "Ricerca completata"
    }

    private var searchStatusColor: Color {
        viewModel.isSearching ? .secondary : .green
    }

    private func lowerQualityResultsText(count: Int) -> String {
        "\(count) risultat\(count == 1 ? "o" : "i") meno affidabil\(count == 1 ? "e" : "i") (<\(Int(viewModel.highQualityThreshold * 100))%)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    searchInfoSection

                    if serviceManager.activeServices.isEmpty {
                        noActiveServicesSection
                    } else {
                        servicesResultsSection
                    }
                }
                .scrollContentBackground(.hidden)

                if viewModel.isFetchingStreams {
                    streamFetchingOverlay
                }
            }
            .navigationTitle("Risultati moduli")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
        .alert("Riproduci", isPresented: $viewModel.showingPlayAlert) {
            playAlertButtons
        } message: {
            playAlertMessage
        }
        .onAppear { startProgressiveSearch() }
        .confirmationDialog("Scegli un server", isPresented: $viewModel.showingStreamMenu, titleVisibility: .visible) {
            serverSelectionDialogContent
        } message: {
            Text("Scegli da quale server riprodurre")
        }
        .confirmationDialog("Scegli la stagione", isPresented: $viewModel.showingSeasonPicker, titleVisibility: .visible) {
            seasonPickerDialogContent
        } message: {
            Text("Stagione \(moduleSearchTarget?.season ?? 1) non trovata. Scegli quella corretta:")
        }
        .confirmationDialog("Scegli l'episodio", isPresented: $viewModel.showingEpisodePicker, titleVisibility: .visible) {
            episodePickerDialogContent
        } message: {
            if let episode = selectedEpisode {
                Text("Scegli l'episodio corretto per S\(episode.seasonNumber)E\(episode.episodeNumber):")
            } else {
                Text("Scegli un episodio:")
            }
        }
        .alert("Modifica titolo di ricerca", isPresented: $viewModel.showingTitleEditor) {
            TextField("Inserisci il titolo di ricerca", text: $viewModel.customSearchTitle)

            Button("Cerca") {
                if !viewModel.customSearchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    performCustomSearch(with: viewModel.customSearchTitle)
                    viewModel.showingTitleEditor = false
                }
            }

            Button("Annulla", role: .cancel) {
                viewModel.customSearchTitle = ""
            }
        } message: {
            Text("Inserisci un nuovo titolo per cercare gli episodi")
        }
        .alert("Errore riproduzione", isPresented: $viewModel.showingStreamError) {
            Button("OK", role: .cancel) { viewModel.streamError = nil }
        } message: {
            if let error = viewModel.streamError {
                Text(error)
            }
        }
        .fullScreenCover(item: $activePlayback) { request in
            HoshiVideoPlayerView(request: request, onStreamLoad: resolveStream)
        }
    }

    @ViewBuilder
    private var searchInfoSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text("Ricerca in corso per:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button {
                    viewModel.customSearchTitle = displayTitle
                    viewModel.showingTitleEditor = true
                } label: {
                    HStack(spacing: 8) {
                        Text(displayTitle)
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)

                        Spacer()

                        Image(systemName: "pencil.circle")
                            .font(.subheadline)
                            .foregroundColor(HoshiPalette.uiAccent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.gray.opacity(0.2))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                if !isMovie {
                    Text(selectedEpisode.map { "Episodio selezionato: S\($0.seasonNumber)E\($0.episodeNumber)" } ?? "Episodio selezionato: nessuno")
                        .font(.caption2)
                        .foregroundColor(selectedEpisode == nil ? .red : .secondary)
                }

                if let episode = selectedEpisode, !episode.name.isEmpty {
                    HStack {
                        Text(episode.name)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(episodeSeasonInfo)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .cornerRadius(8)
                    }
                }

                statusBar
            }
            .padding(.vertical, 8)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    @ViewBuilder
    private var statusBar: some View {
        HStack {
            Text(mediaTypeText)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(mediaTypeColor.opacity(0.2))
                .foregroundColor(mediaTypeColor)
                .cornerRadius(8)

            Spacer()

            if viewModel.isSearching {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text(searchStatusText).font(.caption).foregroundColor(searchStatusColor)
                }
            } else {
                Text(searchStatusText).font(.caption).foregroundColor(searchStatusColor)
            }
        }
    }

    @ViewBuilder
    private var noActiveServicesSection: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 40))
                    .foregroundColor(.orange)

                Text("Nessun modulo attivo")
                    .font(.headline)
                    .fontWeight(.semibold)

                Text("Non hai nessun modulo attivo. Vai su Moduli per aggiungerne e attivarne uno.")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    @ViewBuilder
    private var servicesResultsSection: some View {
        ForEach(Array(serviceManager.activeServices.enumerated()), id: \.element.id) { _, service in
            serviceSection(service: service)
        }
    }

    @ViewBuilder
    private func serviceSection(service: Service) -> some View {
        let results = viewModel.moduleResults[service.id]
        let hasSearched = viewModel.searchedServices.contains(service.id)
        let isCurrentlySearching = viewModel.isSearching && !hasSearched

        if let results = results {
            let filteredResults = filterResults(for: results)

            Section(header: serviceHeader(for: service, highQualityCount: filteredResults.highQuality.count, lowQualityCount: filteredResults.lowQuality.count, isSearching: false)) {
                if results.isEmpty {
                    noResultsRow
                } else {
                    serviceResultsContent(filteredResults: filteredResults, service: service)
                }
            }
            .listRowBackground(Color.white.opacity(0.06))
        } else if isCurrentlySearching {
            Section(header: serviceHeader(for: service, highQualityCount: 0, lowQualityCount: 0, isSearching: true)) {
                searchingRow
            }
            .listRowBackground(Color.white.opacity(0.06))
        } else if !viewModel.isSearching && !hasSearched {
            Section(header: serviceHeader(for: service, highQualityCount: 0, lowQualityCount: 0, isSearching: false)) {
                notSearchedRow
            }
            .listRowBackground(Color.white.opacity(0.06))
        }
    }

    private var noResultsRow: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle").foregroundColor(.orange)
            Text("Nessun risultato").foregroundColor(.secondary)
            Spacer()
        }
        .padding(.vertical, 8)
    }

    private var searchingRow: some View {
        HStack {
            ProgressView().scaleEffect(0.8)
            Text("Ricerca in corso...").foregroundColor(.secondary)
            Spacer()
        }
        .padding(.vertical, 8)
    }

    private var notSearchedRow: some View {
        HStack {
            Image(systemName: "minus.circle").foregroundColor(.gray)
            Text("Non ancora cercato").foregroundColor(.secondary)
            Spacer()
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func serviceResultsContent(filteredResults: (highQuality: [SearchItem], lowQuality: [SearchItem]), service: Service) -> some View {
        ForEach(filteredResults.highQuality, id: \.id) { searchResult in
            MediaResultRow(result: searchResult, episode: selectedEpisode, originalTitle: mediaTitle, alternativeTitle: originalTitle, highQualityThreshold: viewModel.highQualityThreshold, compact: false) {
                viewModel.selectedResult = searchResult
                viewModel.showingPlayAlert = true
            }
        }

        if !filteredResults.lowQuality.isEmpty {
            lowQualityResultsSection(filteredResults: filteredResults, service: service)
        }
    }

    @ViewBuilder
    private func lowQualityResultsSection(filteredResults: (highQuality: [SearchItem], lowQuality: [SearchItem]), service: Service) -> some View {
        let isExpanded = viewModel.expandedServices.contains(service.id)

        Button {
            withAnimation(.easeInOut(duration: 0.3)) {
                if isExpanded {
                    viewModel.expandedServices.remove(service.id)
                } else {
                    viewModel.expandedServices.insert(service.id)
                }
            }
        } label: {
            HStack {
                Image(systemName: "questionmark.circle").foregroundColor(.orange)
                Text(lowerQualityResultsText(count: filteredResults.lowQuality.count))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)

        if isExpanded {
            ForEach(filteredResults.lowQuality, id: \.id) { searchResult in
                MediaResultRow(result: searchResult, episode: selectedEpisode, originalTitle: mediaTitle, alternativeTitle: originalTitle, highQualityThreshold: viewModel.highQualityThreshold, compact: true) {
                    viewModel.selectedResult = searchResult
                    viewModel.showingPlayAlert = true
                }
            }
        }
    }

    @ViewBuilder
    private var playAlertButtons: some View {
        Button("Riproduci") {
            viewModel.showingPlayAlert = false
            if let result = viewModel.selectedResult {
                Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    await playContent(result)
                }
            }
        }
        Button("Annulla", role: .cancel) { viewModel.selectedResult = nil }
    }

    @ViewBuilder
    private var playAlertMessage: some View {
        if let result = viewModel.selectedResult, let episode = selectedEpisode {
            Text("Riprodurre l'episodio \(episode.episodeNumber) di '\(result.title)'?")
        } else if let result = viewModel.selectedResult {
            Text("Riprodurre '\(result.title)'?")
        }
    }

    private var streamFetchingOverlay: some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()

            VStack(spacing: 20) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(1.5)

                VStack(spacing: 8) {
                    Text("Recupero dello stream")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)

                    Text(viewModel.currentFetchingTitle)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.9))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    if !viewModel.streamFetchProgress.isEmpty {
                        Text(viewModel.streamFetchProgress)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .padding(30)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 40)
        }
    }

    @ViewBuilder
    private var serverSelectionDialogContent: some View {
        ForEach(viewModel.streamOptions) { option in
            Button(option.name) {
                if let service = viewModel.pendingService {
                    playStreamURL(option, service: service, allOptions: viewModel.streamOptions, href: viewModel.pendingHref)
                }
            }
        }
        Button("Annulla", role: .cancel) {}
    }

    @ViewBuilder
    private var seasonPickerDialogContent: some View {
        ForEach(Array(viewModel.availableSeasons.enumerated()), id: \.offset) { index, season in
            Button("Stagione \(index + 1) (\(season.count) episodi)") {
                viewModel.selectedSeasonIndex = index
                viewModel.pendingEpisodes = season
                viewModel.showingSeasonPicker = false
                viewModel.showingEpisodePicker = true
            }
        }
        Button("Annulla", role: .cancel) { viewModel.resetPickerState() }
    }

    @ViewBuilder
    private var episodePickerDialogContent: some View {
        ForEach(viewModel.pendingEpisodes, id: \.href) { episode in
            Button("Episodio \(episode.number)") {
                proceedWithSelectedEpisode(episode)
            }
        }
        Button("Annulla", role: .cancel) { viewModel.resetPickerState() }
    }

    private func filterResults(for results: [SearchItem]) -> (highQuality: [SearchItem], lowQuality: [SearchItem]) {
        let sortedResults = results.map { result -> (result: SearchItem, similarity: Double) in
            let primarySimilarity = algorithmManager.calculateSimilarity(original: mediaTitle, result: result.title)
            let originalSimilarity = originalTitle.map { algorithmManager.calculateSimilarity(original: $0, result: result.title) } ?? 0.0
            return (result: result, similarity: max(primarySimilarity, originalSimilarity))
        }.sorted { $0.similarity > $1.similarity }

        let threshold = viewModel.highQualityThreshold
        let highQuality = sortedResults.filter { $0.similarity >= threshold }.map { $0.result }
        let lowQuality = sortedResults.filter { $0.similarity < threshold }.map { $0.result }

        return (highQuality, lowQuality)
    }

    private func startProgressiveSearch() {
        let activeServices = serviceManager.activeServices
        viewModel.totalServicesCount = activeServices.count

        guard !activeServices.isEmpty else {
            viewModel.isSearching = false
            return
        }

        let searchQuery = mediaTitle
        let hasAlternativeTitle = originalTitle.map { !$0.isEmpty && $0.lowercased() != mediaTitle.lowercased() } ?? false

        Task {
            await serviceManager.searchInActiveServicesProgressively(
                query: searchQuery,
                onResult: { service, results in
                    Task { @MainActor in
                        self.viewModel.moduleResults[service.id] = results ?? []
                        self.viewModel.searchedServices.insert(service.id)
                        if results == nil {
                            self.viewModel.failedServices.insert(service.id)
                        } else {
                            self.viewModel.failedServices.remove(service.id)
                        }
                    }
                },
                onComplete: {
                    if hasAlternativeTitle, let altTitle = self.originalTitle {
                        Task {
                            await self.serviceManager.searchInActiveServicesProgressively(
                                query: altTitle,
                                onResult: { service, additionalResults in
                                    Task { @MainActor in
                                        let additional = additionalResults ?? []
                                        let existing = self.viewModel.moduleResults[service.id] ?? []
                                        let existingHrefs = Set(existing.map { $0.href })
                                        let newResults = additional.filter { !existingHrefs.contains($0.href) }
                                        self.viewModel.moduleResults[service.id] = existing + newResults
                                        if additionalResults == nil {
                                            self.viewModel.failedServices.insert(service.id)
                                        }
                                    }
                                },
                                onComplete: {
                                    Task { @MainActor in self.viewModel.isSearching = false }
                                }
                            )
                        }
                    } else {
                        Task { @MainActor in self.viewModel.isSearching = false }
                    }
                }
            )
        }
    }

    /// Re-runs the search with a manually-edited title instead of the TMDB
    /// one — useful when a module's own catalog uses a different title
    /// (a romanized/alternate name, a different regional release name, etc).
    private func performCustomSearch(with customTitle: String) {
        let activeServices = serviceManager.activeServices
        guard !activeServices.isEmpty else { return }

        viewModel.isSearching = true
        viewModel.searchedServices.removeAll()
        viewModel.failedServices.removeAll()
        viewModel.totalServicesCount = activeServices.count

        let searchQuery = customTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            await serviceManager.searchInActiveServicesProgressively(
                query: searchQuery,
                onResult: { service, results in
                    Task { @MainActor in
                        self.viewModel.moduleResults[service.id] = results ?? []
                        self.viewModel.searchedServices.insert(service.id)
                        if results == nil {
                            self.viewModel.failedServices.insert(service.id)
                        } else {
                            self.viewModel.failedServices.remove(service.id)
                        }
                    }
                },
                onComplete: {
                    Task { @MainActor in self.viewModel.isSearching = false }
                }
            )
        }
    }

    @ViewBuilder
    private func serviceHeader(for service: Service, highQualityCount: Int, lowQualityCount: Int, isSearching: Bool = false) -> some View {
        HStack {
            AsyncImage(url: URL(string: service.metadata.iconUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fit)
                default:
                    Image(systemName: "tv.circle").foregroundColor(.secondary)
                }
            }
            .frame(width: 20, height: 20)

            Text(service.metadata.sourceName)
                .font(.subheadline)
                .fontWeight(.medium)

            if viewModel.failedServices.contains(service.id) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundColor(.red)
                    .font(.caption)
                    .padding(.leading, 6)
            }

            Spacer()

            HStack(spacing: 4) {
                if isSearching {
                    ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                } else {
                    if highQualityCount > 0 {
                        Text("\(highQualityCount)")
                            .font(.caption2).fontWeight(.semibold)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(Color.green.opacity(0.2))
                            .foregroundColor(.green)
                            .cornerRadius(4)
                    }
                    if lowQualityCount > 0 {
                        Text("\(lowQualityCount)")
                            .font(.caption2).fontWeight(.semibold)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .foregroundColor(.orange)
                            .cornerRadius(4)
                    }
                }
            }
        }
    }

    private func proceedWithSelectedEpisode(_ episode: EpisodeLink) {
        viewModel.showingEpisodePicker = false

        guard let jsController = viewModel.pendingJSController,
              let service = viewModel.pendingService else {
            Logger.shared.log("Missing controller or service for episode selection", type: "Error")
            viewModel.resetPickerState()
            return
        }

        viewModel.isFetchingStreams = true
        viewModel.streamFetchProgress = "Recupero stream dell'episodio selezionato..."

        fetchStreamForEpisode(episode.href, jsController: jsController, service: service)
    }

    private func fetchStreamForEpisode(_ episodeHref: String, jsController: JSController, service: Service) {
        let softsub = service.metadata.softsub ?? false
        jsController.fetchStreamUrlJS(episodeUrl: episodeHref, softsub: softsub, module: service) { streamResult in
            Task { @MainActor in
                let (streams, subtitles, sources) = streamResult
                self.viewModel.streamFetchProgress = "Elaborazione dati stream..."
                self.processStreamResult(streams: streams, subtitles: subtitles, sources: sources, service: service, href: episodeHref)
                self.viewModel.resetPickerState()
            }
        }
    }

    @MainActor
    private func playContent(_ result: SearchItem) async {
        Logger.shared.log("Starting playback for: \(result.title)", type: "Stream")

        viewModel.isFetchingStreams = true
        viewModel.currentFetchingTitle = result.title
        viewModel.streamFetchProgress = "Inizializzazione..."

        guard let service = serviceManager.activeServices.first(where: { service in
            viewModel.moduleResults[service.id]?.contains { $0.id == result.id } ?? false
        }) else {
            Logger.shared.log("Could not find service for result: \(result.title)", type: "Error")
            viewModel.isFetchingStreams = false
            viewModel.streamError = "Impossibile trovare il modulo per '\(result.title)'. Riprova."
            viewModel.showingStreamError = true
            return
        }

        viewModel.streamFetchProgress = "Caricamento modulo: \(service.metadata.sourceName)"

        let jsController = JSController()
        jsController.loadScript(service.jsScript)

        viewModel.streamFetchProgress = "Recupero episodi..."

        jsController.fetchEpisodesJS(url: result.href) { episodes in
            Task { @MainActor in
                self.handleEpisodesFetched(episodes, result: result, service: service, jsController: jsController)
            }
        }
    }

    @MainActor
    private func handleEpisodesFetched(_ episodes: [EpisodeLink], result: SearchItem, service: Service, jsController: JSController) {
        viewModel.streamFetchProgress = "Trovat\(episodes.count == 1 ? "o" : "i") \(episodes.count) episod\(episodes.count == 1 ? "io" : "i")"
        moduleJSController = jsController
        moduleService = service

        if episodes.isEmpty {
            viewModel.isFetchingStreams = false
            viewModel.streamError = "Nessun episodio trovato per '\(result.title)'. La fonte potrebbe non essere disponibile."
            viewModel.showingStreamError = true
            return
        }

        if isMovie {
            let targetHref = episodes.first?.href ?? result.href
            viewModel.streamFetchProgress = "Preparazione dello stream del film..."
            fetchFinalStream(href: targetHref, jsController: jsController, service: service)
            return
        }

        guard let selectedEp = selectedEpisode else {
            viewModel.isFetchingStreams = false
            viewModel.streamError = "Nessun episodio selezionato. (isMovie=\(isMovie), moduleEpisodesTrovati=\(episodes.count))"
            viewModel.showingStreamError = true
            return
        }

        let target = moduleEpisode(for: (season: selectedEp.seasonNumber, episode: selectedEp.episodeNumber))
        viewModel.streamFetchProgress = "Ricerca episodio S\(target.season)E\(target.episode)..."
        let seasons = ModuleStreamResolving.parseSeasons(from: episodes)
        moduleSeasons = seasons
        let targetSeasonIndex = target.season - 1
        let targetEpisodeNumber = target.episode

        if let targetHref = ModuleStreamResolving.findEpisodeHref(seasons: seasons, seasonIndex: targetSeasonIndex, episodeNumber: targetEpisodeNumber) {
            viewModel.streamFetchProgress = "Episodio trovato, recupero stream..."
            fetchFinalStream(href: targetHref, jsController: jsController, service: service)
        } else {
            showEpisodePicker(seasons: seasons, service: service, jsController: jsController)
        }
    }

    @MainActor
    private func showEpisodePicker(seasons: [[EpisodeLink]], service: Service, jsController: JSController) {
        viewModel.pendingJSController = jsController
        viewModel.pendingService = service
        viewModel.isFetchingStreams = false

        if seasons.count > 1 {
            viewModel.availableSeasons = seasons
            viewModel.showingSeasonPicker = true
        } else if let firstSeason = seasons.first, !firstSeason.isEmpty {
            viewModel.pendingEpisodes = firstSeason
            viewModel.showingEpisodePicker = true
        } else {
            viewModel.streamError = "Nessun episodio trovato in nessuna stagione."
            viewModel.showingStreamError = true
        }
    }

    private func fetchFinalStream(href: String, jsController: JSController, service: Service) {
        let softsub = service.metadata.softsub ?? false
        jsController.fetchStreamUrlJS(episodeUrl: href, softsub: softsub, module: service) { streamResult in
            Task { @MainActor in
                let (streams, subtitles, sources) = streamResult
                self.processStreamResult(streams: streams, subtitles: subtitles, sources: sources, service: service, href: href)
            }
        }
    }

    @MainActor
    private func processStreamResult(streams: [String]?, subtitles: [String]?, sources: [[String: Any]]?, service: Service, href: String) {
        viewModel.streamFetchProgress = "Elaborazione dati stream..."
        // Stored unconditionally (not just on the multi-option path) so playStreamURL can
        // read it back regardless of which branch below calls it.
        viewModel.pendingSubtitles = subtitles

        let availableStreams = ModuleStreamResolving.parseStreamOptions(streams: streams, sources: sources)

        if availableStreams.count > 1 {
            viewModel.streamOptions = availableStreams
            viewModel.pendingService = service
            viewModel.pendingHref = href
            viewModel.isFetchingStreams = false
            viewModel.showingStreamMenu = true
            return
        }

        if let firstStream = availableStreams.first {
            playStreamURL(firstStream, service: service, allOptions: availableStreams, href: href)
        } else if let streamURL = ModuleStreamResolving.extractSingleStreamURL(streams: streams, sources: sources) {
            let single = StreamOption(name: mediaTitle, url: streamURL.url, headers: streamURL.headers, subtitle: nil)
            playStreamURL(single, service: service, allOptions: [], href: href)
        } else {
            viewModel.isFetchingStreams = false
            viewModel.streamError = "Impossibile ottenere un URL di streaming valido. La fonte potrebbe essere temporaneamente non disponibile."
            viewModel.showingStreamError = true
        }
    }

    /// Turns a resolved stream (plus every alternate server known for it) into what
    /// HoshiVideoPlayerView needs to start playing — headers finalized, subtitle tracks
    /// parsed, and every alternate ready for the bottom bar's "Fonte" menu.
    private func buildPlaybackRequest(
        chosen: StreamOption,
        allOptions: [StreamOption],
        subtitles: [String]?,
        service: Service,
        seasonNumber: Int?,
        episodeNumber: Int?
    ) -> HoshiPlaybackRequest? {
        guard let chosenURL = URL(string: chosen.url) else { return nil }

        let title = (seasonNumber != nil && episodeNumber != nil)
            ? "\(mediaTitle) S\(seasonNumber!)E\(episodeNumber!)"
            : mediaTitle

        let sourceOptions = allOptions.isEmpty ? [chosen] : allOptions
        let allStreams: [HoshiAlternateStream] = sourceOptions.compactMap { option in
            guard let url = URL(string: option.url) else { return nil }
            return HoshiAlternateStream(title: option.name, url: url, headers: ModuleStreamResolving.finalizedHeaders(custom: option.headers, service: service))
        }

        var allSubs: [SubtitleTrack] = []
        for (idx, subURLString) in (subtitles ?? []).enumerated() {
            if let url = URL(string: subURLString) {
                allSubs.append(SubtitleTrack(title: "Sottotitoli \(idx + 1)", url: url))
            }
        }

        var request = HoshiPlaybackRequest(
            title: title,
            url: chosenURL,
            headers: ModuleStreamResolving.finalizedHeaders(custom: chosen.headers, service: service),
            isMovie: isMovie,
            tmdbId: tmdbId,
            mediaTitle: mediaTitle,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber
        )
        request.subtitle = chosen.subtitle.flatMap { URL(string: $0) }
        request.allSubtitles = allSubs
        request.allStreams = allStreams.isEmpty
            ? [HoshiAlternateStream(title: title, url: chosenURL, headers: request.headers)]
            : allStreams
        return request
    }

    @MainActor
    private func playStreamURL(_ chosen: StreamOption, service: Service, allOptions: [StreamOption] = [], href: String) {
        // Captured before resetStreamState() clears it — that call runs synchronously,
        // before the Task below gets a chance to read it back.
        let subtitles = viewModel.pendingSubtitles
        viewModel.resetStreamState()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)

            guard let request = self.buildPlaybackRequest(
                chosen: chosen,
                allOptions: allOptions,
                subtitles: subtitles,
                service: service,
                seasonNumber: self.selectedEpisode?.seasonNumber,
                episodeNumber: self.selectedEpisode?.episodeNumber
            ) else {
                self.viewModel.streamError = "URL di streaming non valido. La fonte ha restituito un URL malformato."
                self.viewModel.showingStreamError = true
                return
            }

            if self.downloadMode {
                DownloadManager.shared.enqueue(from: request, posterPath: self.posterPath, episodeTitle: self.selectedEpisode?.name)
                self.dismiss()
                return
            }

            self.moduleService = service
            self.moduleCurrentHref = href
            // Real numbers, straight from selectedEpisode — no module-side
            // translation needed here, this is the one piece of state
            // that's always already in TMDB's own numbering.
            self.currentRealSeason = self.selectedEpisode?.seasonNumber ?? 1
            self.currentRealEpisode = self.selectedEpisode?.episodeNumber ?? 1

            self.activePlayback = request
        }
    }

    /// Resolves the next episode (`.next`) or a fresh URL for what's currently playing
    /// (`.refetchCurrent`), reusing the same module session `playContent` already opened —
    /// no new module search, just another `fetchStreamUrlJS` call against a different href.
    /// Passed to HoshiVideoPlayerView as its `onStreamLoad`.
    @MainActor
    private func resolveStream(_ direction: HoshiStreamLoadDirection) async -> HoshiPlaybackRequest? {
        guard let jsController = moduleJSController, let service = moduleService else { return nil }

        let targetHref: String
        var targetSeason = currentRealSeason
        var targetEpisode = currentRealEpisode

        switch direction {
        case .refetchCurrent:
            guard !moduleCurrentHref.isEmpty else { return nil }
            targetHref = moduleCurrentHref
        case .next:
            guard !isMovie else { return nil }
            // Walk the already-fetched page's own episode list by
            // position, not by translating numbers — this is what makes
            // "next" actually work past the first season: a module can
            // keep a whole multi-season show as one continuous page (One
            // Piece on AnimeWorld, numbered with its own absolute count
            // that has no arithmetic relationship to TMDB's per-season
            // numbers), or split per cour with its own numbering
            // restarting each time (parsed into moduleSeasons' separate
            // groups by ModuleStreamResolving.parseSeasons) — either way,
            // whatever comes right after the current href in fetch order
            // is correctly "the next episode", regardless of what number
            // it's labeled with on the module's own page.
            let flatEpisodes = moduleSeasons.flatMap { $0 }
            if let currentIndex = flatEpisodes.firstIndex(where: { $0.href == moduleCurrentHref }),
               flatEpisodes.indices.contains(currentIndex + 1) {
                targetHref = flatEpisodes[currentIndex + 1].href
                if let next = nextRealEpisode(after: (currentRealSeason, currentRealEpisode)) {
                    targetSeason = next.season
                    targetEpisode = next.episode
                } else {
                    targetEpisode = currentRealEpisode + 1
                }
            } else if let next = nextRealEpisode(after: (currentRealSeason, currentRealEpisode)) {
                // This module page has nothing more, but the show itself
                // has a next real season — there's no way to guess a
                // module href for a season that's a separate catalog
                // entry on the site, so hand off to a fresh module
                // search instead of just giving up.
                onNeedsNextSeasonSearch?(next)
                return nil
            } else {
                return nil
            }
        }

        let softsub = service.metadata.softsub ?? false
        let result: (streams: [String]?, subtitles: [String]?, sources: [[String: Any]]?) = await withCheckedContinuation { continuation in
            jsController.fetchStreamUrlJS(episodeUrl: targetHref, softsub: softsub, module: service) { streamResult in
                continuation.resume(returning: streamResult)
            }
        }

        let options = ModuleStreamResolving.parseStreamOptions(streams: result.streams, sources: result.sources)
        let chosen: StreamOption
        if let first = options.first {
            chosen = first
        } else if let single = ModuleStreamResolving.extractSingleStreamURL(streams: result.streams, sources: result.sources) {
            chosen = StreamOption(name: mediaTitle, url: single.url, headers: single.headers, subtitle: nil)
        } else {
            return nil
        }

        // targetSeason/targetEpisode are already real TMDB numbers at
        // this point — see the .next case above — so they go straight
        // into buildPlaybackRequest, which feeds ProgressManager/
        // DownloadManager (both keyed by TMDB's real numbering).
        guard let request = buildPlaybackRequest(
            chosen: chosen,
            allOptions: options,
            subtitles: result.subtitles,
            service: service,
            seasonNumber: targetSeason,
            episodeNumber: targetEpisode
        ) else {
            return nil
        }

        moduleCurrentHref = targetHref
        currentRealSeason = targetSeason
        currentRealEpisode = targetEpisode

        return request
    }
}

private struct MediaResultRow: View {
    let result: SearchItem
    let episode: TMDBEpisode?
    let originalTitle: String
    let alternativeTitle: String?
    let highQualityThreshold: Double
    let compact: Bool
    let onTap: () -> Void

    private var similarityScore: Double {
        let primary = AlgorithmManager.shared.calculateSimilarity(original: originalTitle, result: result.title)
        let alternative = alternativeTitle.map { AlgorithmManager.shared.calculateSimilarity(original: $0, result: result.title) } ?? 0.0
        return max(primary, alternative)
    }

    private var scoreColor: Color {
        if similarityScore >= highQualityThreshold { return .green }
        else if similarityScore >= 0.75 { return .orange }
        else { return .red }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                AsyncImage(url: URL(string: result.imageUrl)) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().aspectRatio(contentMode: .fill)
                    default:
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.gray.opacity(0.2))
                            .overlay(Image(systemName: "photo").foregroundColor(.gray))
                    }
                }
                .frame(width: compact ? 40 : 70, height: compact ? 55 : 95)
                .clipShape(RoundedRectangle(cornerRadius: compact ? 6 : 8))

                VStack(alignment: .leading, spacing: compact ? 2 : 8) {
                    Text(result.title)
                        .font(compact ? .caption : .subheadline)
                        .fontWeight(compact ? .medium : .semibold)
                        .lineLimit(compact ? 1 : 2)
                        .foregroundColor(.primary)

                    if !compact, let episode {
                        HStack {
                            Image(systemName: "tv").font(.caption).foregroundColor(.secondary)
                            Text("Episodio \(episode.episodeNumber)").font(.caption).foregroundColor(.secondary)
                            if !episode.name.isEmpty {
                                Text("· \(episode.name)").font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    }

                    HStack(spacing: 4) {
                        Text("\(Int(similarityScore * 100))%")
                            .font(.caption2)
                            .fontWeight(.medium)
                            .foregroundColor(scoreColor)
                        Spacer()
                        Image(systemName: compact ? "play.circle" : "play.circle.fill")
                            .font(compact ? .caption : .title2)
                    }
                }

                Spacer()
            }
            .padding(.vertical, compact ? 4 : 8)
        }
        .buttonStyle(.plain)
    }
}
