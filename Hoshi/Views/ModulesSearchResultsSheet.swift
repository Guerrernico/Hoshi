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
//  and the final playback step always uses HoshiPlayer (AVPlayerViewController)
//  instead of branching between that and LunaNew's mpv engine or an external
//  player — see the AVPlayer-only decision made when this feature started.
//  No progress-tracking/resume, since Hoshi has no library/progress system.
//

import SwiftUI
import AVKit
import UIKit

struct StreamOption: Identifiable {
    let id = UUID()
    let name: String
    let url: String
    let headers: [String: String]?
    let subtitle: String?
}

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

    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ModulesSearchResultsViewModel()
    @StateObject private var serviceManager = ServiceManager.shared
    @StateObject private var algorithmManager = AlgorithmManager.shared

    private var displayTitle: String {
        if let episode = selectedEpisode {
            return "\(mediaTitle) S\(episode.seasonNumber)E\(episode.episodeNumber)"
        }
        return mediaTitle
    }

    private var episodeSeasonInfo: String {
        guard let episode = selectedEpisode else { return "" }
        return "S\(episode.seasonNumber)E\(episode.episodeNumber)"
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
            Text("Stagione \(selectedEpisode?.seasonNumber ?? 1) non trovata. Scegli quella corretta:")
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
                    playStreamURL(option.url, service: service, headers: option.headers)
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
                self.processStreamResult(streams: streams, subtitles: subtitles, sources: sources, service: service)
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

        viewModel.streamFetchProgress = "Ricerca episodio S\(selectedEp.seasonNumber)E\(selectedEp.episodeNumber)..."
        let seasons = parseSeasons(from: episodes)
        let targetSeasonIndex = selectedEp.seasonNumber - 1
        let targetEpisodeNumber = selectedEp.episodeNumber

        if let targetHref = findEpisodeHref(seasons: seasons, seasonIndex: targetSeasonIndex, episodeNumber: targetEpisodeNumber) {
            viewModel.streamFetchProgress = "Episodio trovato, recupero stream..."
            fetchFinalStream(href: targetHref, jsController: jsController, service: service)
        } else {
            showEpisodePicker(seasons: seasons, service: service, jsController: jsController)
        }
    }

    private func parseSeasons(from episodes: [EpisodeLink]) -> [[EpisodeLink]] {
        var seasons: [[EpisodeLink]] = []
        var currentSeason: [EpisodeLink] = []
        var lastEpisodeNumber = 0

        for episode in episodes {
            if episode.number == 1 || episode.number <= lastEpisodeNumber {
                if !currentSeason.isEmpty {
                    seasons.append(currentSeason)
                    currentSeason = []
                }
            }
            currentSeason.append(episode)
            lastEpisodeNumber = episode.number
        }

        if !currentSeason.isEmpty {
            seasons.append(currentSeason)
        }

        return seasons
    }

    private func findEpisodeHref(seasons: [[EpisodeLink]], seasonIndex: Int, episodeNumber: Int) -> String? {
        if seasonIndex >= 0 && seasonIndex < seasons.count {
            if let episode = seasons[seasonIndex].first(where: { $0.number == episodeNumber }) {
                return episode.href
            }
        }

        for season in seasons {
            if let episode = season.first(where: { $0.number == episodeNumber }) {
                return episode.href
            }
        }

        return nil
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
                self.processStreamResult(streams: streams, subtitles: subtitles, sources: sources, service: service)
            }
        }
    }

    @MainActor
    private func processStreamResult(streams: [String]?, subtitles: [String]?, sources: [[String: Any]]?, service: Service) {
        viewModel.streamFetchProgress = "Elaborazione dati stream..."

        let availableStreams = parseStreamOptions(streams: streams, sources: sources)

        if availableStreams.count > 1 {
            viewModel.streamOptions = availableStreams
            viewModel.pendingSubtitles = subtitles
            viewModel.pendingService = service
            viewModel.isFetchingStreams = false
            viewModel.showingStreamMenu = true
            return
        }

        if let firstStream = availableStreams.first {
            playStreamURL(firstStream.url, service: service, headers: firstStream.headers)
        } else if let streamURL = extractSingleStreamURL(streams: streams, sources: sources) {
            playStreamURL(streamURL.url, service: service, headers: streamURL.headers)
        } else {
            viewModel.isFetchingStreams = false
            viewModel.streamError = "Impossibile ottenere un URL di streaming valido. La fonte potrebbe essere temporaneamente non disponibile."
            viewModel.showingStreamError = true
        }
    }

    private func parseStreamOptions(streams: [String]?, sources: [[String: Any]]?) -> [StreamOption] {
        var availableStreams: [StreamOption] = []

        if let sources = sources, !sources.isEmpty {
            for (idx, source) in sources.enumerated() {
                guard let rawUrl = source["streamUrl"] as? String ?? source["url"] as? String, !rawUrl.isEmpty else { continue }
                let title = (source["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let headers = safeConvertToHeaders(source["headers"])
                let subtitle = source["subtitle"] as? String
                let option = StreamOption(
                    name: title?.isEmpty == false ? title! : "Stream \(idx + 1)",
                    url: rawUrl,
                    headers: headers,
                    subtitle: subtitle
                )
                availableStreams.append(option)
            }
        } else if let streams = streams, streams.count > 1 {
            availableStreams = parseStreamStrings(streams)
        }

        return availableStreams
    }

    private func parseStreamStrings(_ streams: [String]) -> [StreamOption] {
        var options: [StreamOption] = []
        var index = 0
        var unnamedCount = 1

        while index < streams.count {
            let entry = streams[index]
            if isURL(entry) {
                options.append(StreamOption(name: "Stream \(unnamedCount)", url: entry, headers: nil, subtitle: nil))
                unnamedCount += 1
                index += 1
            } else {
                let nextIndex = index + 1
                if nextIndex < streams.count, isURL(streams[nextIndex]) {
                    options.append(StreamOption(name: entry, url: streams[nextIndex], headers: nil, subtitle: nil))
                    index += 2
                } else {
                    index += 1
                }
            }
        }

        return options
    }

    private func isURL(_ value: String) -> Bool {
        let lowercased = value.lowercased()
        return lowercased.hasPrefix("http://") || lowercased.hasPrefix("https://")
    }

    private func extractSingleStreamURL(streams: [String]?, sources: [[String: Any]]?) -> (url: String, headers: [String: String]?)? {
        if let sources = sources, let firstSource = sources.first {
            if let streamUrl = firstSource["streamUrl"] as? String {
                return (streamUrl, safeConvertToHeaders(firstSource["headers"]))
            } else if let urlString = firstSource["url"] as? String {
                return (urlString, safeConvertToHeaders(firstSource["headers"]))
            }
        } else if let streams = streams, !streams.isEmpty {
            let urlCandidates = streams.filter { $0.hasPrefix("http") }
            if let firstURL = urlCandidates.first {
                return (firstURL, nil)
            } else if let first = streams.first {
                return (first, nil)
            }
        }
        return nil
    }

    private func safeConvertToHeaders(_ value: Any?) -> [String: String]? {
        guard let value = value else { return nil }
        if value is NSNull { return nil }

        if let headers = value as? [String: String] {
            return headers
        }

        if let headersAny = value as? [String: Any] {
            var safeHeaders: [String: String] = [:]
            for (key, val) in headersAny {
                if let stringValue = val as? String {
                    safeHeaders[key] = stringValue
                } else if let numberValue = val as? NSNumber {
                    safeHeaders[key] = numberValue.stringValue
                } else if !(val is NSNull) {
                    safeHeaders[key] = String(describing: val)
                }
            }
            return safeHeaders.isEmpty ? nil : safeHeaders
        }

        return nil
    }

    @MainActor
    private func playStreamURL(_ url: String, service: Service, headers: [String: String]?) {
        viewModel.resetStreamState()

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)

            guard let streamURL = URL(string: url) else {
                viewModel.streamError = "URL di streaming non valido. La fonte ha restituito un URL malformato."
                viewModel.showingStreamError = true
                return
            }

            let serviceURL = service.metadata.baseUrl
            var finalHeaders: [String: String] = [
                "Origin": serviceURL,
                "Referer": serviceURL,
                "User-Agent": URLSession.randomUserAgent
            ]

            if let custom = headers {
                for (k, v) in custom {
                    finalHeaders[k] = v
                }
                if finalHeaders["User-Agent"] == nil {
                    finalHeaders["User-Agent"] = URLSession.randomUserAgent
                }
            }

            let playerVC = HoshiPlayer()
            let asset = AVURLAsset(url: streamURL, options: ["AVURLAssetHTTPHeaderFieldsKey": finalHeaders])
            let item = AVPlayerItem(asset: asset)
            playerVC.player = AVPlayer(playerItem: item)

            if isMovie {
                playerVC.mediaInfo = .movie(id: tmdbId, title: mediaTitle)
            } else if let episode = selectedEpisode {
                playerVC.mediaInfo = .episode(showId: tmdbId, showTitle: mediaTitle, seasonNumber: episode.seasonNumber, episodeNumber: episode.episodeNumber)
            }

            playerVC.modalPresentationStyle = .fullScreen

            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let rootVC = windowScene.windows.first?.rootViewController {
                rootVC.topmostViewController().present(playerVC, animated: true) {
                    playerVC.player?.play()
                }
            } else {
                Logger.shared.log("Failed to find root view controller to present player", type: "Error")
            }
        }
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
