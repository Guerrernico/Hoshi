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
//  same as LunaNew. The "+" button opens AddToLibrarySheet (see Hoshi/Library/)
//  to save this title into the library, mirroring LunaNew's own
//  AddToCollectionView. The trophy button next to it opens a menu to file this
//  title into either of the two personal Tier Lists (see
//  Hoshi/Account/TierListManager.swift) - Hoshi-only, not from LunaNew.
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
    @ObservedObject private var customSeasonManager = CustomSeasonManager.shared
    /// Which DisplaySeason tile is highlighted — distinct from
    /// `selectedSeason` since several tiles can share the same real TMDB
    /// season (see CustomSeasonManager).
    @State private var selectedDisplaySeasonId: String?
    /// The highlighted tile's own slice of `seasonDetail.episodes` — nil
    /// (show everything) only until the first selection lands.
    @State private var selectedEpisodeRange: ClosedRange<Int>?
    /// Non-nil while CustomSeasonSplitEditorView is up for this real season.
    @State private var editingSeasonSplit: TMDBSeason?
    /// Bumped by selectTile(_:showId:) and by findFirstUnwatchedEpisode()
    /// right before it applies its result — findFirstUnwatchedEpisode()
    /// can take a while on a show with many seasons (it fetches every one
    /// up to the first unwatched episode), and without this check its
    /// result would unconditionally overwrite whatever season the user
    /// had already tapped manually in the meantime.
    @State private var seasonSelectionToken = 0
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
        var isDownload: Bool = false
    }
    @State private var moduleSearchContext: ModuleSearchContext?
    @StateObject private var downloadManager = DownloadManager.shared
    @State private var isResolvingPlayback = false
    @State private var movieProgress: Double = 0.0
    @State private var showingAddToLibrary = false
    @ObservedObject private var tierListManager = TierListManager.shared
    @State private var recommendations: [MediaCardItem] = []
    /// Collapsed by default — see recommendationsSection.
    @State private var isRecommendationsExpanded = false
    @State private var selectedRecommendation: MediaCardItem?
    /// The best trailer TMDB has on file for this title, if any — populated
    /// by loadTrailer(), played via isShowingTrailer rather than bound
    /// directly to this (a fullScreenCover(item:) on this itself would pop
    /// up the moment it loads, with no tap involved).
    @State private var trailer: TMDBVideo?
    @State private var isShowingTrailer = false

    private let headerHeight: CGFloat = 550

    private var synopsis: String {
        movieDetail?.overview ?? tvShowDetail?.overview ?? ""
    }

    /// The title module searches use — the user's own name for it if they've
    /// renamed it in the library, otherwise TMDB's.
    private var searchTitle: String {
        LibraryManager.shared.customTitle(forItemId: item.id, isMovie: item.mediaType == .movie) ?? item.title
    }

    /// `.navigationDestination(item:)` needs iOS 17; this bridges the same
    /// push-on-select pattern DiscoverView uses down to Hoshi's iOS 16
    /// minimum — see its own copy of this same comment.
    private var isShowingRecommendationDetail: Binding<Bool> {
        Binding(
            get: { selectedRecommendation != nil },
            set: { isPresented in if !isPresented { selectedRecommendation = nil } }
        )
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
        .gesture(
            DragGesture()
                .onEnded { value in
                    if value.translation.width > 100 && abs(value.translation.height) < 50 {
                        dismiss()
                    }
                }
        )
        .task { await loadDetails() }
        .task { await loadRecommendations() }
        .task { await loadTrailer() }
        .navigationDestination(isPresented: isShowingRecommendationDetail) {
            if let selectedRecommendation {
                MediaDetailView(item: selectedRecommendation)
            }
        }
        .fullScreenCover(isPresented: $isShowingTrailer) {
            if let trailer {
                TrailerPlayerView(videoKey: trailer.key)
            }
        }
        .sheet(item: $editingSeasonSplit) { season in
            CustomSeasonSplitEditorView(showId: item.id, season: season)
        }
        .sheet(item: $moduleSearchContext) { context in
            ModulesSearchResultsSheet(
                mediaTitle: searchTitle,
                originalTitle: searchTitle == item.title ? nil : item.title,
                isMovie: item.mediaType == .movie,
                selectedEpisode: context.episode,
                tmdbId: item.id,
                downloadMode: context.isDownload,
                posterPath: item.posterPath,
                seasonTiles: allDisplayTiles,
                onNeedsNextSeasonSearch: { target in
                    continueToNextSeason(season: target.season, episode: target.episode)
                }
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
        ScrollView {
            LazyVStack(spacing: 0) {
                heroSection
                contentSection
            }
        }
        .scrollIndicators(.visible)
        .ignoresSafeArea(edges: .top)
    }

    private var heroSection: some View {
        ZStack(alignment: .bottom) {
            StretchyDetailBackdrop(image: backdropImage, headerHeight: headerHeight)
            gradientOverlay
            headerTitle
        }
        // mainScrollView only ignores the top safe area (contentSection
        // below still wants normal side margins), which in portrait has no
        // visible effect since the side safe area is 0 there anyway — in
        // landscape it left the backdrop short of the real screen edges on
        // both sides. headerTitle keeps its own .padding(.horizontal)
        // regardless, so the title text itself stays safely inset either way.
        .ignoresSafeArea(edges: .horizontal)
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
                movieProgressSection
                movieDetailsSection
                recommendationsSection
            } else {
                tvDetailsSection
                recommendationsSection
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
                .hoshiFrostedBackground()
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(isResolvingPlayback)
            .contextMenu {
                if item.mediaType == .movie {
                    // <5% (not started): only "Segna come Completato".
                    // 5%–95%: both buttons.
                    // >95% (completed): only "Resetta i Progressi".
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
                } else {
                    Button {
                        ProgressManager.shared.markAllSeriesEpisodesAsWatched(showId: item.id, tvShowDetail: tvShowDetail)
                    } label: {
                        Label("Segna tutte le stagioni come Viste", systemImage: "checkmark.circle.fill")
                    }

                    Button(role: .destructive) {
                        resetAllSeriesProgress()
                    } label: {
                        Label("Reset progresso di tutte le stagioni", systemImage: "arrow.counterclockwise")
                    }
                }
            }

            Button {
                showingAddToLibrary = true
            } label: {
                Image(systemName: "plus")
                    .font(.title2)
                    .frame(width: 42, height: 42)
                    .hoshiFrostedBackground()
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Menu {
                ForEach(tierListManager.lists) { list in
                    let isIn = tierListManager.isInList(list.id, mediaId: item.id, isMovie: item.mediaType == .movie)
                    Button {
                        tierListManager.toggle(
                            mediaId: item.id,
                            title: item.title,
                            posterPath: item.posterPath,
                            isMovie: item.mediaType == .movie,
                            inList: list.id
                        )
                    } label: {
                        if isIn {
                            Label(list.name, systemImage: "checkmark")
                        } else {
                            Text(list.name)
                        }
                    }
                }
            } label: {
                let isInAny = tierListManager.isInAnyList(mediaId: item.id, isMovie: item.mediaType == .movie)
                Image(systemName: isInAny ? "trophy.fill" : "trophy")
                    .font(.title2)
                    .frame(width: 42, height: 42)
                    .hoshiFrostedBackground()
                    .foregroundStyle(isInAny ? HoshiPalette.uiAccent : .white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            // Only for movies: a TV show's download has to name a specific
            // episode, which is what EpisodeRow's own download action is for.
            if item.mediaType == .movie {
                movieDownloadButton
            }
        }
        .padding(.horizontal)
        .sheet(isPresented: $showingAddToLibrary) {
            AddToLibrarySheet(item: LibraryItem(
                id: item.id,
                title: item.title,
                posterPath: item.posterPath,
                isMovie: item.mediaType == .movie,
                voteAverage: movieDetail?.voteAverage ?? tvShowDetail?.voteAverage ?? item.voteAverage,
                releaseDate: movieDetail?.releaseDate ?? tvShowDetail?.firstAirDate ?? item.year
            ))
        }
    }

    private var movieDownloadItem: DownloadItem? {
        downloadManager.item(tmdbId: item.id, isMovie: true, seasonNumber: nil, episodeNumber: nil)
    }

    private var movieDownloadButton: some View {
        Button {
            guard movieDownloadItem == nil else { return }
            moduleSearchContext = ModuleSearchContext(episode: nil, isDownload: true)
        } label: {
            Group {
                switch movieDownloadItem?.status {
                case .completed:
                    Image(systemName: "checkmark.circle.fill")
                case .downloading, .queued:
                    ProgressView().tint(.white)
                case .failed, .none:
                    Image(systemName: "arrow.down.circle")
                }
            }
            .font(.title2)
            .frame(width: 42, height: 42)
            .hoshiFrostedBackground()
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .contextMenu {
            if let downloadItem = movieDownloadItem {
                Button(role: .destructive) {
                    downloadManager.remove(id: downloadItem.id)
                } label: {
                    Label(
                        downloadItem.status == .completed ? "Elimina Download" : "Annulla Download",
                        systemImage: "trash"
                    )
                }
            }
        }
    }

    /// Same idea as LunaNew's own movie progress bar under the play button:
    /// a thin linear bar filled to how much of the movie has been watched,
    /// plus a "Completato" badge once it's done.
    @ViewBuilder
    private var movieProgressSection: some View {
        let displayValue = movieProgress >= 0.95 ? 1.0 : movieProgress

        ProgressView(value: displayValue)
            .progressViewStyle(LinearProgressViewStyle(tint: HoshiPalette.uiAccent))
            .frame(height: 6)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(.horizontal)
            .padding(.top, 8)
            .onAppear { refreshMovieProgress() }
            .onReceive(NotificationCenter.default.publisher(for: .playerDidClose)) { _ in
                refreshMovieProgress()
            }

        if movieProgress >= 0.95 {
            HStack {
                Spacer()
                Text("Completato")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal)
            .padding(.top, 4)
        }
    }

    private func refreshMovieProgress() {
        movieProgress = ProgressManager.shared.getMovieProgress(movieId: item.id, title: item.title)
        if movieProgress >= 0.95 {
            ProgressManager.shared.markMovieAsWatched(movieId: item.id, title: item.title)
        }
    }

    @ViewBuilder
    private var movieDetailsSection: some View {
        if let movie = movieDetail {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Dettagli")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    Spacer()
                    trailerButton
                }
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
                .hoshiFrostedBackground()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private var tvDetailsSection: some View {
        if let show = tvShowDetail {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Dettagli")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                    Spacer()
                    trailerButton
                }
                .padding(.horizontal)
                .padding(.top)

                VStack(spacing: 12) {
                    if !allDisplayTiles.isEmpty {
                        DetailRow(title: "Stagioni", value: "\(allDisplayTiles.count)")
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
                .hoshiFrostedBackground()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contextMenu {
                    if let season = unsplitSoleSeason(of: show) {
                        Button {
                            editingSeasonSplit = season
                        } label: {
                            Label("Sistema le stagioni", systemImage: "square.stack.3d.up")
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    /// Only a show with exactly one real TMDB season, not yet split into
    /// several, has no season tile at all to long-press for
    /// "Dividi in più stagioni" — this is this card's own long-press entry
    /// point into the same editor for exactly that case. A show with
    /// several real seasons, or one already split, keeps using the season
    /// selector's own long-press instead, so this returns nil there.
    private func unsplitSoleSeason(of show: TMDBTVShowWithSeasons) -> TMDBSeason? {
        let seasons = show.seasons.filter { $0.seasonNumber > 0 }
        guard seasons.count == 1, let season = seasons.first else { return nil }
        let tiles = DisplaySeason.tiles(for: season, splits: customSeasonManager.splits(showId: item.id, seasonNumber: season.seasonNumber))
        return tiles.count <= 1 ? season : nil
    }

    /// The play button on "Dettagli"'s own row — only shows up once
    /// loadTrailer() actually finds one.
    @ViewBuilder
    private var trailerButton: some View {
        if trailer != nil {
            Button {
                isShowingTrailer = true
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.white.opacity(0.15), in: Circle())
            }
        }
    }

    /// A collapsible "Se ti è piaciuto, potrebbe interessarti:" card —
    /// closed by default (just the header row), opens to a horizontal
    /// shelf of TMDB's own recommendations for this exact title. Sits
    /// between the details card and the season/episode list for a show, or
    /// after the details card for a movie (which has no season list to sit
    /// above).
    @ViewBuilder
    private var recommendationsSection: some View {
        if !recommendations.isEmpty {
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isRecommendationsExpanded.toggle()
                    }
                } label: {
                    HStack {
                        Text("Se ti è piaciuto, potrebbe interessarti:")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .fontWeight(.semibold)
                            .foregroundStyle(.white.opacity(0.6))
                            .rotationEffect(.degrees(isRecommendationsExpanded ? 180 : 0))
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isRecommendationsExpanded {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(recommendations) { recommended in
                                SearchResultCard(item: recommended)
                                    .frame(width: 120)
                                    .onTapGesture { selectedRecommendation = recommended }
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.bottom, 16)
                }
            }
            .hoshiFrostedBackground()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)
        }
    }

    @ViewBuilder
    private var seasonsSection: some View {
        if let show = tvShowDetail {
            let seasons = show.seasons.filter { $0.seasonNumber > 0 }
            if !seasons.isEmpty {
                let tiles = displayTiles(for: seasons)
                if tiles.count > 1 {
                    Text("Stagioni")
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal)
                        .padding(.top)

                    seasonSelector(tiles: tiles, showId: show.id)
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

    /// Every real TMDB season expanded through CustomSeasonManager's own
    /// splits (see DisplaySeason.tiles) — a show with no splits anywhere
    /// gets back exactly `seasons`, one tile each, same as before this
    /// feature existed.
    private func displayTiles(for seasons: [TMDBSeason]) -> [DisplaySeason] {
        seasons
            .sorted { $0.seasonNumber < $1.seasonNumber }
            .flatMap { season in
                DisplaySeason.tiles(for: season, splits: customSeasonManager.splits(showId: item.id, seasonNumber: season.seasonNumber))
            }
    }

    private func seasonSelector(tiles: [DisplaySeason], showId: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(tiles) { tile in
                    Button {
                        selectTile(tile, showId: showId)
                    } label: {
                        VStack(spacing: 8) {
                            AsyncImage(url: tile.fullPosterURL) { phase in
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
                                    .stroke(selectedDisplaySeasonId == tile.id ? Color.white : Color.clear, lineWidth: 2)
                            )

                            Text(tile.title)
                                .font(.caption)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .frame(width: 80)
                                .foregroundStyle(selectedDisplaySeasonId == tile.id ? .white : .gray)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            Task { await markSeason(tile, showId: showId, watched: true) }
                        } label: {
                            Label("Segna Stagione come Completata", systemImage: "checkmark.circle.fill")
                        }

                        Button(role: .destructive) {
                            Task { await markSeason(tile, showId: showId, watched: false) }
                        } label: {
                            Label("Resetta Progressi Stagione", systemImage: "arrow.counterclockwise")
                        }

                        Divider()

                        Button {
                            if let realSeason = tvShowDetail?.seasons.first(where: { $0.seasonNumber == tile.realSeasonNumber }) {
                                editingSeasonSplit = realSeason
                            }
                        } label: {
                            Label("Dividi in più stagioni", systemImage: "scissors")
                        }
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    /// Tapping a tile only re-fetches when it belongs to a different real
    /// TMDB season than the one already loaded — switching between two
    /// slices of the same long season (the whole point of this feature)
    /// reuses the episode list already in memory instead of refetching it.
    private func selectTile(_ tile: DisplaySeason, showId: Int) {
        seasonSelectionToken += 1
        selectedDisplaySeasonId = tile.id
        selectedEpisodeRange = tile.episodeRange
        guard selectedSeason?.seasonNumber != tile.realSeasonNumber,
              let realSeason = tvShowDetail?.seasons.first(where: { $0.seasonNumber == tile.realSeasonNumber })
        else { return }
        selectedSeason = realSeason
        Task { await loadSeason(showId: showId, season: realSeason) }
    }

    /// Called by ModulesSearchResultsSheet when auto-advance exhausts the
    /// current module page but a next real TMDB season exists (see its
    /// own onNeedsNextSeasonSearch doc) — closes the current module
    /// sheet and reopens a fresh one for that season's episode, the same
    /// path "Riproduci" itself goes through, since there's no way to
    /// guess a module href for a season that's a separate catalog entry
    /// on the site.
    private func continueToNextSeason(season: Int, episode: Int) {
        moduleSearchContext = nil
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let detail = try? await TMDBService.shared.seasonDetail(tvShowId: item.id, seasonNumber: season),
                  let nextEpisode = detail.episodes.first(where: { $0.episodeNumber == episode }),
                  let realSeason = tvShowDetail?.seasons.first(where: { $0.seasonNumber == season })
            else { return }
            await MainActor.run {
                seasonSelectionToken += 1
                selectedSeason = realSeason
                seasonDetail = detail
                applyDisplaySelection(for: realSeason, episodeNumber: episode)
                moduleSearchContext = ModuleSearchContext(episode: nextEpisode)
            }
        }
    }

    @ViewBuilder
    private var episodeList: some View {
        if let seasonDetail {
            let episodes = selectedEpisodeRange.map { range in
                seasonDetail.episodes.filter { range.contains($0.episodeNumber) }
            } ?? seasonDetail.episodes
            if episodes.isEmpty {
                // TEMPORARY diagnostic (see the "episodi spariti su One
                // Piece/Naruto" investigation) — seasonDetail loaded fine
                // but filtering it against selectedEpisodeRange zeroed it
                // out. Pinpoints whether seasonDetail is for the wrong
                // season, has no episodes at all, or the range itself is
                // off, instead of silently showing nothing.
                diagnosticView(
                    "DEBUG: seasonDetail S\(seasonDetail.seasonNumber) ha \(seasonDetail.episodes.count) episodi (numeri \(seasonDetail.episodes.map(\.episodeNumber).min().map(String.init) ?? "-")...\(seasonDetail.episodes.map(\.episodeNumber).max().map(String.init) ?? "-")) · range selezionato: \(rangeDescription) · selectedSeason: S\(selectedSeason.map { String($0.seasonNumber) } ?? "nil")"
                )
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(episodes) { episode in
                        EpisodeRow(episode: episode, showId: item.id, showTitle: item.title) {
                            moduleSearchContext = ModuleSearchContext(episode: episode, isDownload: true)
                        }
                        .onTapGesture {
                            moduleSearchContext = ModuleSearchContext(episode: episode)
                        }
                    }
                }
                .padding(.horizontal)
            }
        } else if isLoadingSeason {
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("Caricamento episodi…")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            // TEMPORARY diagnostic — got here because loadSeason's fetch
            // threw and left seasonDetail nil with isLoadingSeason
            // already false, which previously rendered nothing at all
            // with no indication anything had gone wrong.
            diagnosticView("DEBUG: seasonDetail è nil, nessun caricamento in corso (il fetch ha probabilmente lanciato un errore) · selectedSeason: S\(selectedSeason.map { String($0.seasonNumber) } ?? "nil")")
        }
    }

    private var rangeDescription: String {
        selectedEpisodeRange.map { "\($0.lowerBound)...\($0.upperBound)" } ?? "nil"
    }

    /// TEMPORARY — remove once the empty-episode-list cause is confirmed.
    private func diagnosticView(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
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
                // Same resolution as "Riproduci": lands on whichever season
                // has the first not-yet-watched episode (sets selectedSeason
                // and seasonDetail as a side effect), not just season 1.
                _ = await findFirstUnwatchedEpisode()
            }
        } catch {
            await MainActor.run {
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    /// Feeds recommendationsSection — kept as its own independent `.task`
    /// rather than folded into loadDetails(), so a slow/failed
    /// recommendations request never holds up or errors out the rest of
    /// the screen; worst case the section just doesn't appear.
    private func loadRecommendations() async {
        do {
            recommendations = item.mediaType == .movie
                ? try await TMDBService.shared.movieRecommendations(id: item.id)
                : try await TMDBService.shared.tvRecommendations(id: item.id)
        } catch {
            recommendations = []
        }
    }

    /// Feeds the play button next to "Dettagli" — same independent,
    /// failure-tolerant shape as loadRecommendations(): no trailer on file
    /// just means the button doesn't show.
    private func loadTrailer() async {
        do {
            let videos = item.mediaType == .movie
                ? try await TMDBService.shared.movieVideos(id: item.id)
                : try await TMDBService.shared.tvVideos(id: item.id)
            trailer = videos.bestTrailer
        } catch {
            trailer = nil
        }
    }

    /// Same idea as LunaNew's own `searchInServices()`, but tracing the whole
    /// series in absolute order (season 1 first) rather than just the
    /// currently-selected season onward: "Riproduci" resumes at the first
    /// episode that isn't marked watched. Always goes through the async
    /// path since correctness means checking every season's watched status,
    /// not just whichever one happens to already be loaded.
    private func resolvePlaybackEpisode() {
        guard item.mediaType != .movie else {
            moduleSearchContext = ModuleSearchContext(episode: nil)
            return
        }

        guard !isResolvingPlayback else { return }
        isResolvingPlayback = true

        Task {
            let episode = await findFirstUnwatchedEpisode()
            await MainActor.run {
                isResolvingPlayback = false
                moduleSearchContext = ModuleSearchContext(episode: episode)
            }
        }
    }

    /// Walks every season in ascending order and, within each, every
    /// episode in order, returning the first one `ProgressManager` doesn't
    /// have marked as watched. Also naturally skips seasons with no episode
    /// data (some very long-running shows — One Piece confirmed — have a
    /// "first" season on TMDB with zero episodes listed). If every episode
    /// is already watched, starts over from the very first one.
    private func findFirstUnwatchedEpisode() async -> TMDBEpisode? {
        guard let show = tvShowDetail else { return nil }
        let token = seasonSelectionToken

        let orderedSeasons = show.seasons
            .filter { $0.seasonNumber > 0 }
            .sorted { $0.seasonNumber < $1.seasonNumber }

        // Fetched in parallel — awaiting one season at a time here used
        // to take several seconds on a show with many seasons (One
        // Piece: 23 real seasons), during which selectTile(_:showId:)
        // could still run and get silently overwritten once this
        // finally landed; seasonSelectionToken below guards against
        // that now too.
        var detailsBySeason: [Int: TMDBSeasonDetail] = [:]
        await withTaskGroup(of: (Int, TMDBSeasonDetail?).self) { group in
            for season in orderedSeasons {
                if let seasonDetail, seasonDetail.seasonNumber == season.seasonNumber {
                    detailsBySeason[season.seasonNumber] = seasonDetail
                    continue
                }
                group.addTask {
                    let detail = try? await TMDBService.shared.seasonDetail(tvShowId: show.id, seasonNumber: season.seasonNumber)
                    return (season.seasonNumber, detail)
                }
            }
            for await (seasonNumber, detail) in group {
                if let detail { detailsBySeason[seasonNumber] = detail }
            }
        }

        var firstEpisodeOverall: TMDBEpisode?
        var firstSeasonWithEpisodes: TMDBSeason?
        var firstSeasonDetailWithEpisodes: TMDBSeasonDetail?

        for season in orderedSeasons {
            guard let detail = detailsBySeason[season.seasonNumber], !detail.episodes.isEmpty else { continue }
            let episodes = detail.episodes

            if firstEpisodeOverall == nil {
                firstEpisodeOverall = episodes.first
                firstSeasonWithEpisodes = season
                firstSeasonDetailWithEpisodes = detail
            }

            if let unwatched = episodes.first(where: {
                !ProgressManager.shared.isEpisodeWatched(showId: show.id, seasonNumber: season.seasonNumber, episodeNumber: $0.episodeNumber)
            }) {
                await MainActor.run {
                    guard self.seasonSelectionToken == token else { return }
                    self.seasonSelectionToken += 1
                    self.selectedSeason = season
                    self.seasonDetail = detail
                    self.applyDisplaySelection(for: season, episodeNumber: unwatched.episodeNumber)
                }
                return unwatched
            }
        }

        if let firstSeasonWithEpisodes, let firstSeasonDetailWithEpisodes, let firstEpisodeOverall {
            await MainActor.run {
                guard self.seasonSelectionToken == token else { return }
                self.seasonSelectionToken += 1
                self.selectedSeason = firstSeasonWithEpisodes
                self.seasonDetail = firstSeasonDetailWithEpisodes
                self.applyDisplaySelection(for: firstSeasonWithEpisodes, episodeNumber: firstEpisodeOverall.episodeNumber)
            }
        }
        return firstEpisodeOverall
    }

    /// Highlights whichever DisplaySeason tile actually contains
    /// `episodeNumber` and narrows episodeList to its slice — keeps the
    /// season selector in sync when findFirstUnwatchedEpisode() lands on a
    /// season/episode on its own, outside of selectTile(_:showId:).
    private func applyDisplaySelection(for season: TMDBSeason, episodeNumber: Int) {
        let splits = customSeasonManager.splits(showId: item.id, seasonNumber: season.seasonNumber)
        let tiles = DisplaySeason.tiles(for: season, splits: splits)
        guard let match = tiles.first(where: { $0.episodeRange.contains(episodeNumber) }) else { return }
        selectedDisplaySeasonId = match.id
        selectedEpisodeRange = match.episodeRange
    }

    /// Every real TMDB season expanded through CustomSeasonManager's own
    /// splits, in order — handed to ModulesSearchResultsSheet so it can
    /// translate real TMDB (season, episode) numbers into whatever a
    /// module itself calls that same episode once a split is in play (see
    /// that file's own moduleEpisode(for:)/nextRealEpisode(after:)). Empty
    /// for a movie, or a show with no seasons at all.
    private var allDisplayTiles: [DisplaySeason] {
        guard let show = tvShowDetail else { return [] }
        return displayTiles(for: show.seasons.filter { $0.seasonNumber > 0 })
    }

    /// Long-press on "Riproduci" for a show — same as LunaNew's own
    /// "Reset progress for all seasons". Episode rows darken/undarken on
    /// their own since they already listen for ProgressManager's save
    /// notification.
    private func resetAllSeriesProgress() {
        guard let show = tvShowDetail else { return }

        Task {
            for season in show.seasons.filter({ $0.seasonNumber > 0 }).sorted(by: { $0.seasonNumber < $1.seasonNumber }) {
                guard let detail = try? await TMDBService.shared.seasonDetail(tvShowId: item.id, seasonNumber: season.seasonNumber) else {
                    continue
                }
                for episode in detail.episodes {
                    ProgressManager.shared.resetEpisodeProgress(showId: item.id, seasonNumber: season.seasonNumber, episodeNumber: episode.episodeNumber)
                }
            }
        }
    }

    /// Long-press a season thumbnail — fetches that real season's episode
    /// list fresh (it may not be the currently-loaded one), then marks/
    /// resets just the tile's own slice of it: for an untouched (unsplit)
    /// season that's every episode in it, same as before this feature
    /// existed; for a split one, just that one "sub-season"'s episodes.
    private func markSeason(_ tile: DisplaySeason, showId: Int, watched: Bool) async {
        guard let detail = try? await TMDBService.shared.seasonDetail(tvShowId: showId, seasonNumber: tile.realSeasonNumber) else {
            return
        }
        let episodes = detail.episodes.filter { tile.episodeRange.contains($0.episodeNumber) }
        if watched {
            ProgressManager.shared.markSeasonAsWatched(showId: showId, showTitle: item.title, seasonNumber: tile.realSeasonNumber, episodes: episodes)
        } else {
            ProgressManager.shared.resetSeasonProgress(showId: showId, seasonNumber: tile.realSeasonNumber, episodes: episodes)
        }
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
            // Was swallowed with zero trace before — the episode list
            // just rendered nothing with no way to tell a fetch failure
            // apart from any other empty state. See episodeList's own
            // TEMPORARY diagnostic view for the on-screen side of this.
            Logger.shared.log("Failed to load season \(season.seasonNumber) for show \(showId): \(error.localizedDescription)", type: "MediaDetailView")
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
