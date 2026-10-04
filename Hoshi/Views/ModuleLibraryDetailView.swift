//
//  ModuleLibraryDetailView.swift
//  Hoshi
//
//  The detail/playback screen for a title saved directly from a module's own
//  catalog (see ModuleCatalogSearchView and LibraryItem.moduleSource) — no
//  TMDB data backs it at all, so unlike MediaDetailView this can't show a
//  synopsis, genres or air dates; it only knows what the module itself
//  reports. Episodes are fetched fresh from the module every time this opens
//  (no local cache), grouped into seasons and played through the same
//  stream-resolution helpers ModulesSearchResultsSheet uses (see
//  ModuleStreamResolving) once a specific episode's href is known.
//
//  Deliberately not wired here (a disclosed gap, not an oversight): the
//  Discover screen's "Continua a guardare" row, which resumes playback by
//  re-searching a module for the TMDB title — a module-only item has no
//  TMDB title to search with, only the exact href it was saved from, so
//  that entry point doesn't apply. Per-episode watch progress is still
//  tracked normally through ProgressManager (keyed by LibraryItem's
//  synthetic id) and shown in this screen's own episode list.
//

import SwiftUI

struct ModuleLibraryDetailView: View {
    let item: LibraryItem

    @StateObject private var serviceManager = ServiceManager.shared

    @State private var resolvedService: Service?
    @State private var jsController: JSController?
    @State private var seasons: [[EpisodeLink]] = []
    @State private var isLoadingEpisodes = true
    @State private var loadErrorMessage: String?
    @State private var selectedSeasonIndex = 0

    @State private var isFetchingStream = false
    @State private var fetchingEpisodeNumber: Int?
    @State private var streamOptions: [StreamOption] = []
    @State private var showingStreamMenu = false
    @State private var streamError: String?
    @State private var showingStreamError = false

    @State private var pendingHref = ""
    @State private var pendingSeasonNumber = 1
    @State private var pendingEpisodeNumber = 1
    @State private var pendingSubtitles: [String]?

    @State private var activePlayback: HoshiPlaybackRequest?
    @State private var movieProgress: Double = 0.0

    private var source: ModuleLibrarySource? { item.moduleSource }

    private var posterURL: URL? {
        source?.posterURL.flatMap { URL(string: $0) }
    }

    var body: some View {
        ZStack {
            HoshiBackground()

            if isLoadingEpisodes {
                ProgressView().tint(.white)
            } else if let loadErrorMessage {
                ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: loadErrorMessage)
            } else {
                List {
                    headerSection

                    if item.isMovie {
                        movieSection
                    } else {
                        episodesSection
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollIndicators(.visible)
            }
        }
        .navigationTitle(item.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await loadEpisodes() }
        .onAppear {
            if item.isMovie {
                movieProgress = ProgressManager.shared.getMovieProgress(movieId: item.id, title: item.title)
            }
        }
        .alert("Errore riproduzione", isPresented: $showingStreamError) {
            Button("OK", role: .cancel) { streamError = nil }
        } message: {
            if let streamError { Text(streamError) }
        }
        .confirmationDialog("Scegli un server", isPresented: $showingStreamMenu, titleVisibility: .visible) {
            ForEach(streamOptions) { option in
                Button(option.name) { play(option, allOptions: streamOptions) }
            }
            Button("Annulla", role: .cancel) {}
        }
        .fullScreenCover(item: $activePlayback) { request in
            HoshiVideoPlayerView(request: request, onStreamLoad: resolveStream)
        }
    }

    @ViewBuilder
    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                AsyncImage(url: posterURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(Color.white.opacity(0.1))
                    }
                }
                .frame(width: 90, height: 135)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        if item.isMovie {
                            Text(item.title)
                        } else {
                            Text(item.title)
                                .contextMenu {
                                    Button {
                                        markAllEpisodesAsWatched()
                                    } label: {
                                        Label("Segna tutte le stagioni come Viste", systemImage: "checkmark.circle.fill")
                                    }
                                    Button(role: .destructive) {
                                        resetAllProgress()
                                    } label: {
                                        Label("Reset progresso di tutte le stagioni", systemImage: "arrow.counterclockwise")
                                    }
                                }
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                    if let source {
                        Text("Salvato da \(source.sourceName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if resolvedService == nil, !isLoadingEpisodes {
                        Label("Modulo non disponibile", systemImage: "exclamationmark.triangle")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    @ViewBuilder
    private var movieSection: some View {
        Section {
            Button {
                guard let href = seasons.first?.first?.href ?? source?.href else { return }
                startStream(href: href, seasonNumber: nil, episodeNumber: nil)
            } label: {
                HStack {
                    Image(systemName: "play.fill")
                    Text("Riproduci")
                    Spacer()
                    if isFetchingStream {
                        ProgressView().scaleEffect(0.8)
                    }
                }
                .foregroundStyle(.white)
            }
            .disabled(isFetchingStream || resolvedService == nil)
            .contextMenu {
                if movieProgress < 0.95 {
                    Button {
                        ProgressManager.shared.markMovieAsWatched(movieId: item.id, title: item.title)
                        movieProgress = 1.0
                    } label: {
                        Label("Segna come Completato", systemImage: "checkmark.circle")
                    }
                }
                if movieProgress >= 0.05 {
                    Button(role: .destructive) {
                        ProgressManager.shared.resetMovieProgress(movieId: item.id, title: item.title)
                        movieProgress = 0.0
                    } label: {
                        Label("Resetta i Progressi", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        }
        .listRowBackground(Color.white.opacity(0.06))
    }

    @ViewBuilder
    private var episodesSection: some View {
        if seasons.isEmpty {
            Section {
                Text("Nessun episodio trovato per questo titolo.")
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.white.opacity(0.06))
        } else {
            if seasons.count > 1 {
                Section {
                    Picker("Stagione", selection: $selectedSeasonIndex) {
                        ForEach(seasons.indices, id: \.self) { index in
                            Text("Stagione \(index + 1)").tag(index)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                }
                .listRowBackground(Color.white.opacity(0.06))
            }

            Section {
                ForEach(currentSeasonEpisodes) { episode in
                    episodeRow(episode)
                }
            }
            .listRowBackground(Color.white.opacity(0.06))
        }
    }

    private var currentSeasonEpisodes: [EpisodeLink] {
        guard seasons.indices.contains(selectedSeasonIndex) else { return [] }
        return seasons[selectedSeasonIndex]
    }

    private func episodeRow(_ episode: EpisodeLink) -> some View {
        let seasonNumber = selectedSeasonIndex + 1
        return ModuleEpisodeRow(
            episode: episode,
            showId: item.id,
            seasonNumber: seasonNumber,
            isFirstEpisodeOfSeries: seasonNumber == 1 && episode.number == 1,
            isFetchingThisEpisode: isFetchingStream && fetchingEpisodeNumber == episode.number,
            isDisabled: isFetchingStream || resolvedService == nil,
            onPlay: { startStream(href: episode.href, seasonNumber: seasonNumber, episodeNumber: episode.number) },
            onMarkAllPreviousWatched: { markAllPreviousAsWatched(seasonNumber: seasonNumber, episodeNumber: episode.number) }
        )
    }

    /// Local equivalents of ProgressManager's own bulk helpers
    /// (markPreviousEpisodesAsWatched / markAllSeriesEpisodesAsWatched /
    /// MediaDetailView's resetAllSeriesProgress) — those all fetch earlier
    /// seasons from TMDB by id, which would silently no-op for a module-only
    /// item's synthetic id. `seasons` is already the module's own full
    /// episode list fetched in loadEpisodes(), so there's no TMDB call
    /// needed at all here.
    private func markAllPreviousAsWatched(seasonNumber: Int, episodeNumber: Int) {
        for s in 1..<seasonNumber {
            let seasonIndex = s - 1
            guard seasons.indices.contains(seasonIndex) else { continue }
            for ep in seasons[seasonIndex] {
                ProgressManager.shared.markEpisodeAsWatched(showId: item.id, seasonNumber: s, episodeNumber: ep.number)
            }
        }
        if episodeNumber > 1 {
            for e in 1..<episodeNumber {
                ProgressManager.shared.markEpisodeAsWatched(showId: item.id, seasonNumber: seasonNumber, episodeNumber: e)
            }
        }
    }

    private func markAllEpisodesAsWatched() {
        for (index, season) in seasons.enumerated() {
            let seasonNumber = index + 1
            for episode in season {
                ProgressManager.shared.markEpisodeAsWatched(showId: item.id, seasonNumber: seasonNumber, episodeNumber: episode.number)
            }
        }
    }

    private func resetAllProgress() {
        for (index, season) in seasons.enumerated() {
            let seasonNumber = index + 1
            for episode in season {
                ProgressManager.shared.resetEpisodeProgress(showId: item.id, seasonNumber: seasonNumber, episodeNumber: episode.number)
            }
        }
    }

    // MARK: - Loading

    private func loadEpisodes() async {
        guard let source = item.moduleSource else {
            loadErrorMessage = "Titolo non valido."
            isLoadingEpisodes = false
            return
        }

        guard let service = serviceManager.services.first(where: { $0.id == source.serviceId }) else {
            loadErrorMessage = "Il modulo \"\(source.sourceName)\" non è più installato. Reinstallalo dalla schermata Moduli per continuare a guardare questo titolo."
            isLoadingEpisodes = false
            return
        }

        resolvedService = service
        let controller = JSController()
        controller.loadScript(service.jsScript)
        jsController = controller

        let episodes: [EpisodeLink] = await withCheckedContinuation { continuation in
            controller.fetchEpisodesJS(url: source.href) { episodes in
                continuation.resume(returning: episodes)
            }
        }

        var groupedSeasons = ModuleStreamResolving.parseSeasons(from: episodes)
        if groupedSeasons.isEmpty && !episodes.isEmpty {
            groupedSeasons = [episodes]
        }
        seasons = groupedSeasons
        isLoadingEpisodes = false
    }

    // MARK: - Playback

    private func startStream(href: String, seasonNumber: Int?, episodeNumber: Int?) {
        guard let service = resolvedService, let controller = jsController else { return }

        isFetchingStream = true
        fetchingEpisodeNumber = episodeNumber
        pendingSeasonNumber = seasonNumber ?? 1
        pendingEpisodeNumber = episodeNumber ?? 1
        pendingHref = href

        let softsub = service.metadata.softsub ?? false
        controller.fetchStreamUrlJS(episodeUrl: href, softsub: softsub, module: service) { streamResult in
            Task { @MainActor in
                let (streams, subtitles, sources) = streamResult
                self.pendingSubtitles = subtitles
                self.handleStreamResult(streams: streams, sources: sources, service: service)
            }
        }
    }

    @MainActor
    private func handleStreamResult(streams: [String]?, sources: [[String: Any]]?, service: Service) {
        let options = ModuleStreamResolving.parseStreamOptions(streams: streams, sources: sources)

        if options.count > 1 {
            streamOptions = options
            isFetchingStream = false
            showingStreamMenu = true
            return
        }

        if let first = options.first {
            play(first, allOptions: options)
        } else if let single = ModuleStreamResolving.extractSingleStreamURL(streams: streams, sources: sources) {
            play(StreamOption(name: item.title, url: single.url, headers: single.headers, subtitle: nil), allOptions: [])
        } else {
            isFetchingStream = false
            streamError = "Impossibile ottenere un URL di streaming valido. La fonte potrebbe essere temporaneamente non disponibile."
            showingStreamError = true
        }
    }

    @MainActor
    private func play(_ chosen: StreamOption, allOptions: [StreamOption]) {
        guard let service = resolvedService, let request = buildPlaybackRequest(
            chosen: chosen,
            allOptions: allOptions,
            subtitles: pendingSubtitles,
            service: service,
            seasonNumber: item.isMovie ? nil : pendingSeasonNumber,
            episodeNumber: item.isMovie ? nil : pendingEpisodeNumber
        ) else {
            isFetchingStream = false
            streamError = "URL di streaming non valido. La fonte ha restituito un URL malformato."
            showingStreamError = true
            return
        }

        isFetchingStream = false
        fetchingEpisodeNumber = nil
        activePlayback = request
    }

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
            ? "\(item.title) S\(seasonNumber!)E\(episodeNumber!)"
            : item.title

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
            isMovie: item.isMovie,
            tmdbId: item.id,
            mediaTitle: item.title,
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
    private func resolveStream(_ direction: HoshiStreamLoadDirection) async -> HoshiPlaybackRequest? {
        guard let service = resolvedService, let controller = jsController else { return nil }

        let targetHref: String
        var targetSeason = pendingSeasonNumber
        var targetEpisode = pendingEpisodeNumber

        switch direction {
        case .refetchCurrent:
            guard !pendingHref.isEmpty else { return nil }
            targetHref = pendingHref
        case .next:
            guard !item.isMovie else { return nil }
            if let href = ModuleStreamResolving.findEpisodeHref(seasons: seasons, seasonIndex: pendingSeasonNumber - 1, episodeNumber: pendingEpisodeNumber + 1) {
                targetHref = href
                targetEpisode = pendingEpisodeNumber + 1
            } else if let href = ModuleStreamResolving.findEpisodeHref(seasons: seasons, seasonIndex: pendingSeasonNumber, episodeNumber: 1) {
                targetHref = href
                targetSeason = pendingSeasonNumber + 1
                targetEpisode = 1
            } else {
                return nil
            }
        }

        let softsub = service.metadata.softsub ?? false
        let result: (streams: [String]?, subtitles: [String]?, sources: [[String: Any]]?) = await withCheckedContinuation { continuation in
            controller.fetchStreamUrlJS(episodeUrl: targetHref, softsub: softsub, module: service) { streamResult in
                continuation.resume(returning: streamResult)
            }
        }

        let options = ModuleStreamResolving.parseStreamOptions(streams: result.streams, sources: result.sources)
        let chosen: StreamOption
        if let first = options.first {
            chosen = first
        } else if let single = ModuleStreamResolving.extractSingleStreamURL(streams: result.streams, sources: result.sources) {
            chosen = StreamOption(name: item.title, url: single.url, headers: single.headers, subtitle: nil)
        } else {
            return nil
        }

        guard let request = buildPlaybackRequest(
            chosen: chosen,
            allOptions: options,
            subtitles: result.subtitles,
            service: service,
            seasonNumber: item.isMovie ? nil : targetSeason,
            episodeNumber: item.isMovie ? nil : targetEpisode
        ) else {
            return nil
        }

        pendingHref = targetHref
        pendingSeasonNumber = targetSeason
        pendingEpisodeNumber = targetEpisode

        return request
    }
}

/// Same watched-state/progress refresh pattern as EpisodeRow.swift (its own
/// @State refreshed via .onAppear and the .progressDataDidUpdate
/// notification, not computed inline) so the checkmark and context menu here
/// update immediately after playback ends or a menu action runs, not just on
/// this screen's next full reload.
private struct ModuleEpisodeRow: View {
    let episode: EpisodeLink
    let showId: Int
    let seasonNumber: Int
    let isFirstEpisodeOfSeries: Bool
    let isFetchingThisEpisode: Bool
    let isDisabled: Bool
    let onPlay: () -> Void
    let onMarkAllPreviousWatched: () -> Void

    @State private var isWatched = false
    @State private var episodeProgress: Double = 0.0

    var body: some View {
        Button(action: onPlay) {
            HStack {
                Image(systemName: isWatched ? "checkmark.circle.fill" : "play.circle")
                    .foregroundStyle(isWatched ? .green : .white)
                Text("Episodio \(episode.number)")
                    .foregroundStyle(.white)
                Spacer()
                if isFetchingThisEpisode {
                    ProgressView().scaleEffect(0.8)
                }
            }
        }
        .disabled(isDisabled)
        .onAppear { refreshWatchedStatus() }
        .onReceive(NotificationCenter.default.publisher(for: .progressDataDidUpdate)) { _ in
            refreshWatchedStatus()
        }
        .contextMenu {
            if !isFirstEpisodeOfSeries {
                Button {
                    onMarkAllPreviousWatched()
                } label: {
                    Label("Segna tutti i Precedenti come Visti", systemImage: "checkmark.circle.fill")
                }
            }

            if !isWatched {
                Button {
                    markAsCompleted()
                } label: {
                    Label("Segna come Completato", systemImage: "checkmark.circle")
                }
            }

            if episodeProgress > 0 {
                Button(role: .destructive) {
                    resetProgress()
                } label: {
                    Label("Resetta i Progressi", systemImage: "arrow.counterclockwise")
                }
            }
        }
    }

    private func refreshWatchedStatus() {
        isWatched = ProgressManager.shared.isEpisodeWatched(showId: showId, seasonNumber: seasonNumber, episodeNumber: episode.number)
        episodeProgress = ProgressManager.shared.getEpisodeProgress(showId: showId, seasonNumber: seasonNumber, episodeNumber: episode.number)
    }

    private func markAsCompleted() {
        ProgressManager.shared.markEpisodeAsWatched(showId: showId, seasonNumber: seasonNumber, episodeNumber: episode.number)
        isWatched = true
        episodeProgress = 1.0
    }

    private func resetProgress() {
        ProgressManager.shared.resetEpisodeProgress(showId: showId, seasonNumber: seasonNumber, episodeNumber: episode.number)
        isWatched = false
        episodeProgress = 0.0
    }
}
