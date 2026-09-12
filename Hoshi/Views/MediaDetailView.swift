//
//  MediaDetailView.swift
//  Hoshi
//
//  Same screen and information as LunaNew's MediaDetailView: a stretchy
//  backdrop header whose ambient color tints the whole screen, the title
//  (logo artwork if TMDB has one, otherwise plain text), an expandable
//  synopsis, a details card (runtime/genres/release date/rating/age rating
//  for movies; seasons/episodes/genres/rating/air dates/status for shows),
//  and for shows a season selector plus the episode list.
//
//  "Riproduci" and tapping an episode both open ModulesSearchResultsSheet,
//  same as LunaNew. Bookmark/add-to-collection are still inert placeholders
//  — Hoshi has no library system yet for them to act on.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct MediaDetailView: View {
    let item: MediaCardItem

    @Environment(\.dismiss) private var dismiss

    @State private var movieDetail: TMDBMovieDetail?
    @State private var tvShowDetail: TMDBTVShowWithSeasons?
    @State private var selectedSeason: TMDBSeason?
    @State private var seasonDetail: TMDBSeasonDetail?
    @State private var isLoadingSeason = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var ambientColor: Color = .black
    @State private var backdropImage: UIImage?
    @State private var logoURL: URL?
    @State private var showFullSynopsis = false
    /// Drives ModulesSearchResultsSheet as a single atomic value instead of a
    /// separate `showing` bool + `episode` state pair — with two separate
    /// @State vars, `.sheet(isPresented:)` could read the episode's *old*
    /// value on presentation if the two updates landed in different render
    /// passes, which is exactly what made the very first "Riproduci"/episode
    /// tap in a session fail while a second, different one right after
    /// always worked (by then the stale value had caught up).
    private struct ModuleSearchContext: Identifiable {
        let id = UUID()
        let episode: TMDBEpisode?
    }
    @State private var moduleSearchContext: ModuleSearchContext?
    @State private var isResolvingPlayback = false

    private let headerHeight: CGFloat = 550

    private var synopsis: String {
        movieDetail?.overview ?? tvShowDetail?.overview ?? ""
    }

    var body: some View {
        ZStack {
            ambientColor.ignoresSafeArea()

            if isLoading {
                loadingView
            } else if let errorMessage {
                errorView(errorMessage)
            } else {
                mainScrollView
            }

            backButton
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task { await loadDetails() }
        .sheet(item: $moduleSearchContext) { context in
            ModulesSearchResultsSheet(
                mediaTitle: item.title,
                originalTitle: nil,
                isMovie: item.mediaType == .movie,
                selectedEpisode: context.episode,
                tmdbId: item.id
            )
        }
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(.white)
                .scaleEffect(1.4)
            Text("Caricamento…")
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
            Text("Errore")
                .font(.title2)
                .foregroundStyle(.white)
            Text(message)
                .font(.body)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button("Riprova") { Task { await loadDetails() } }
                .padding(.top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var backButton: some View {
        VStack {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(.leading)
                .padding(.top, 8)

                Spacer()
            }
            Spacer()
        }
    }

    private var mainScrollView: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0) {
                heroSection
                contentSection
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var heroSection: some View {
        ZStack(alignment: .bottom) {
            StretchyDetailBackdrop(image: backdropImage, headerHeight: headerHeight)
            gradientOverlay
            headerTitle
        }
    }

    private var gradientOverlay: some View {
        LinearGradient(
            stops: [
                .init(color: ambientColor.opacity(0.0), location: 0.0),
                .init(color: ambientColor.opacity(0.4), location: 0.2),
                .init(color: ambientColor.opacity(0.6), location: 0.5),
                .init(color: ambientColor.opacity(1.0), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 120)
    }

    @ViewBuilder
    private var headerTitle: some View {
        Group {
            if let logoURL {
                AsyncImage(url: logoURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 280, maxHeight: 100)
                            .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 2)
                    default:
                        titleText
                    }
                }
            } else {
                titleText
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.bottom, 10)
        .padding(.horizontal)
    }

    private var titleText: some View {
        Text(item.title)
            .font(.largeTitle)
            .fontWeight(.bold)
            .foregroundStyle(.white)
            .lineLimit(3)
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 2)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var contentSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            synopsisSection
            actionButtonsRow

            if item.mediaType == .movie {
                movieDetailsSection
            } else {
                tvDetailsSection
                seasonsSection
            }

            Spacer(minLength: 50)
        }
    }

    @ViewBuilder
    private var synopsisSection: some View {
        if !synopsis.isEmpty {
            Text(showFullSynopsis ? synopsis : String(synopsis.prefix(200)) + (synopsis.count > 200 ? "…" : ""))
                .font(.body)
                .foregroundStyle(.white)
                .lineLimit(showFullSynopsis ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        showFullSynopsis.toggle()
                    }
                }
        }
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            Button {
                resolvePlaybackEpisode()
            } label: {
                HStack {
                    if isResolvingPlayback {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "play.fill")
                    }
                    Text("Riproduci")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.15))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(isResolvingPlayback)

            Image(systemName: "bookmark")
                .font(.title2)
                .frame(width: 42, height: 42)
                .background(Color.white.opacity(0.15))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            Image(systemName: "plus")
                .font(.title2)
                .frame(width: 42, height: 42)
                .background(Color.white.opacity(0.15))
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var movieDetailsSection: some View {
        if let movie = movieDetail {
            VStack(alignment: .leading, spacing: 8) {
                Text("Dettagli")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal)
                    .padding(.top)

                VStack(spacing: 12) {
                    if let runtime = movie.runtime, runtime > 0 {
                        DetailRow(title: "Durata", value: movie.runtimeFormatted)
                    }
                    if !movie.genres.isEmpty {
                        DetailRow(title: "Generi", value: movie.genres.map(\.name).joined(separator: ", "))
                    }
                    if let releaseDate = movie.releaseDate, !releaseDate.isEmpty {
                        DetailRow(title: "Data di uscita", value: releaseDate)
                    }
                    if movie.voteAverage > 0 {
                        DetailRow(title: "Voto", value: String(format: "%.1f/10", movie.voteAverage))
                    }
                    if let ageRating = movie.ageRating {
                        DetailRow(title: "Classificazione", value: ageRating)
                    }
                    if let tagline = movie.tagline, !tagline.isEmpty {
                        DetailRow(title: "Tagline", value: tagline)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 16)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private var tvDetailsSection: some View {
        if let show = tvShowDetail {
            VStack(alignment: .leading, spacing: 8) {
                Text("Dettagli")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal)
                    .padding(.top)

                VStack(spacing: 12) {
                    if let seasons = show.numberOfSeasons, seasons > 0 {
                        DetailRow(title: "Stagioni", value: "\(seasons)")
                    }
                    if let episodes = show.numberOfEpisodes, episodes > 0 {
                        DetailRow(title: "Episodi", value: "\(episodes)")
                    }
                    if !show.genres.isEmpty {
                        DetailRow(title: "Generi", value: show.genres.map(\.name).joined(separator: ", "))
                    }
                    if show.voteAverage > 0 {
                        DetailRow(title: "Voto", value: String(format: "%.1f/10", show.voteAverage))
                    }
                    if let ageRating = show.ageRating {
                        DetailRow(title: "Classificazione", value: ageRating)
                    }
                    if let firstAirDate = show.firstAirDate, !firstAirDate.isEmpty {
                        DetailRow(title: "Prima messa in onda", value: firstAirDate)
                    }
                    if let lastAirDate = show.lastAirDate, !lastAirDate.isEmpty {
                        DetailRow(title: "Ultima messa in onda", value: lastAirDate)
                    }
                    if let status = show.status {
                        DetailRow(title: "Stato", value: status)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 16)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private var seasonsSection: some View {
        if let show = tvShowDetail {
            let seasons = show.seasons.filter { $0.seasonNumber > 0 }
            if !seasons.isEmpty {
                if seasons.count > 1 {
                    Text("Stagioni")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal)
                        .padding(.top)

                    seasonSelector(seasons: seasons, showId: show.id)
                }

                Text("Episodi")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal)
                    .padding(.top)

                episodeList
            }
        }
    }

    private func seasonSelector(seasons: [TMDBSeason], showId: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(seasons) { season in
                    Button {
                        selectedSeason = season
                        Task { await loadSeason(showId: showId, season: season) }
                    } label: {
                        VStack(spacing: 8) {
                            AsyncImage(url: season.fullPosterURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().aspectRatio(2 / 3, contentMode: .fill)
                                default:
                                    Color.white.opacity(0.08)
                                }
                            }
                            .frame(width: 80, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(selectedSeason?.id == season.id ? Color.white : Color.clear, lineWidth: 2)
                            )

                            Text(season.name)
                                .font(.caption)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .frame(width: 80)
                                .foregroundStyle(selectedSeason?.id == season.id ? .white : .gray)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    @ViewBuilder
    private var episodeList: some View {
        if let seasonDetail {
            LazyVStack(spacing: 12) {
                ForEach(seasonDetail.episodes) { episode in
                    EpisodeRow(episode: episode)
                        .onTapGesture {
                            moduleSearchContext = ModuleSearchContext(episode: episode)
                        }
                }
            }
            .padding(.horizontal)
        } else if isLoadingSeason {
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("Caricamento episodi…")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }

    private func loadDetails() async {
        isLoading = true
        errorMessage = nil

        async let backdropTask: UIImage? = loadBackdropImage()

        do {
            if item.mediaType == .movie {
                async let detailTask = TMDBService.shared.movieDetail(id: item.id)
                async let logoTask = TMDBService.shared.titleLogoURL(for: item)
                let (detail, logo, backdrop) = try await (detailTask, logoTask, backdropTask)
                await MainActor.run {
                    self.movieDetail = detail
                    self.logoURL = logo
                    self.applyBackdrop(backdrop)
                    self.isLoading = false
                }
            } else {
                async let detailTask = TMDBService.shared.tvShowDetail(id: item.id)
                async let logoTask = TMDBService.shared.titleLogoURL(for: item)
                let (detail, logo, backdrop) = try await (detailTask, logoTask, backdropTask)
                await MainActor.run {
                    self.tvShowDetail = detail
                    self.logoURL = logo
                    self.applyBackdrop(backdrop)
                    self.isLoading = false
                }
                if let firstSeason = detail.seasons.first(where: { $0.seasonNumber > 0 }) {
                    await MainActor.run { self.selectedSeason = firstSeason }
                    await loadSeason(showId: detail.id, season: firstSeason)
                }
            }
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    /// Same idea as LunaNew's own `searchInServices()`: for a TV show, the
    /// episode list can still be loading when the user taps "Riproduci" (a
    /// second network call, after `tvShowDetail` already made the screen
    /// interactive) — wait for it instead of opening the picker with nil.
    ///
    /// That alone isn't enough for every show, though: some very long-running
    /// ones (One Piece confirmed) have a "first" season on TMDB with zero
    /// episodes listed, so this also walks every other season in order —
    /// same as LunaNew's own fallback — until one actually has episodes.
    private func resolvePlaybackEpisode() {
        guard item.mediaType != .movie else {
            moduleSearchContext = ModuleSearchContext(episode: nil)
            return
        }

        if let episode = seasonDetail?.episodes.first {
            moduleSearchContext = ModuleSearchContext(episode: episode)
            return
        }

        guard !isResolvingPlayback else { return }
        isResolvingPlayback = true

        Task {
            let episode = await findFirstPlayableEpisode()
            await MainActor.run {
                isResolvingPlayback = false
                moduleSearchContext = ModuleSearchContext(episode: episode)
            }
        }
    }

    /// Tries the currently-selected (or default) season first via the normal
    /// `loadSeason` path so the UI's season selector stays in sync, then
    /// walks every remaining season in ascending order until one has at
    /// least one episode.
    private func findFirstPlayableEpisode() async -> TMDBEpisode? {
        guard let show = tvShowDetail else { return nil }

        if let season = selectedSeason ?? show.seasons.first(where: { $0.seasonNumber > 0 }) {
            await loadSeason(showId: show.id, season: season)
            if let episode = seasonDetail?.episodes.first {
                return episode
            }
        }

        let remainingSeasons = show.seasons
            .filter { $0.seasonNumber > 0 && $0.seasonNumber != selectedSeason?.seasonNumber }
            .sorted { $0.seasonNumber < $1.seasonNumber }

        for season in remainingSeasons {
            guard let detail = try? await TMDBService.shared.seasonDetail(tvShowId: show.id, seasonNumber: season.seasonNumber) else {
                continue
            }
            if let episode = detail.episodes.first {
                await MainActor.run {
                    self.selectedSeason = season
                    self.seasonDetail = detail
                }
                return episode
            }
        }

        return nil
    }

    private func applyBackdrop(_ image: UIImage?) {
        backdropImage = image
        ambientColor = Color.ambientColor(from: image)
    }

    private func loadBackdropImage() async -> UIImage? {
        guard let url = item.fullBackdropURL ?? item.fullPosterURL else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }

    private func loadSeason(showId: Int, season: TMDBSeason) async {
        isLoadingSeason = true
        await MainActor.run { self.seasonDetail = nil }
        do {
            let detail = try await TMDBService.shared.seasonDetail(tvShowId: showId, seasonNumber: season.seasonNumber)
            await MainActor.run {
                self.seasonDetail = detail
                self.isLoadingSeason = false
            }
        } catch {
            await MainActor.run { self.isLoadingSeason = false }
        }
    }
}

/// Same "stretchy" mechanic as the Discover hero, but fed an already-decoded
/// UIImage (fetched once to also derive the ambient background color).
private struct StretchyDetailBackdrop: View {
    let image: UIImage?
    let headerHeight: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let deltaY = geometry.frame(in: .global).minY
            let height = headerHeight + max(0, deltaY)
            let offset = min(0, -deltaY)

            Color.clear
                .overlay(
                    Group {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.08)
                        }
                    },
                    alignment: .center
                )
                .clipped()
                .frame(height: height)
                .offset(y: offset)
        }
        .frame(height: headerHeight)
    }
}
