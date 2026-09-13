//
//  ContinueWatchingRow.swift
//  Hoshi
//
//  Adapted from LunaNew's own ContinueWatchingSection/ContinueWatchingCard
//  (Views/HomeView.swift) — a horizontally-scrolling row of backdrop cards,
//  same shape as Hoshi's other MediaRow-style rows, shown on Discover right
//  above "Ultime uscite al cinema" only when there's something in progress.
//
//  Differences from LunaNew: KFImage → AsyncImage, TMDBService's own
//  titleLogoURL(for:) instead of getBestLogo(from images:), no tvOS/hover
//  branches (Hoshi is iOS-only).
//

import SwiftUI

struct ContinueWatchingSection: View {
    let items: [ContinueWatchingItem]
    var onSelect: (SearchTarget) -> Void = { _ in }
    var onShowDetails: (MediaCardItem) -> Void = { _ in }

    /// What tapping a card should open — enough to drive
    /// ModulesSearchResultsSheet the same way an episode row or "Riproduci"
    /// does, without this row needing to fetch the full media detail first.
    /// Identifiable so it can drive `.sheet(item:)` directly — same reason
    /// MediaDetailView switched to this shape: a separate `showing` bool
    /// paired with a separately-set value risks the sheet reading a stale
    /// value if the two updates land in different render passes.
    struct SearchTarget: Identifiable {
        let id = UUID()
        let mediaTitle: String
        let isMovie: Bool
        let selectedEpisode: TMDBEpisode?
        let tmdbId: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Continua a Guardare")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(items) { item in
                        ContinueWatchingCard(item: item, onSelect: onSelect, onShowDetails: onShowDetails)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

private struct ContinueWatchingCard: View {
    let item: ContinueWatchingItem
    let onSelect: (ContinueWatchingSection.SearchTarget) -> Void
    let onShowDetails: (MediaCardItem) -> Void

    @State private var backdropURL: URL?
    @State private var logoURL: URL?
    @State private var title: String = ""
    @State private var isLoaded = false

    private let cardWidth: CGFloat = 260
    private let cardHeight: CGFloat = 146

    private var displayTitle: String {
        title.isEmpty ? item.title : title
    }

    private var mediaCardItemForLogo: MediaCardItem {
        MediaCardItem(
            id: item.tmdbId,
            title: displayTitle,
            posterPath: nil,
            backdropPath: nil,
            mediaType: item.isMovie ? .movie : .tv,
            year: nil,
            voteAverage: nil
        )
    }

    private var selectedEpisode: TMDBEpisode? {
        guard !item.isMovie, let seasonNumber = item.seasonNumber, let episodeNumber = item.episodeNumber else {
            return nil
        }
        return TMDBEpisode(
            id: Int("\(item.tmdbId)\(seasonNumber)\(episodeNumber)") ?? item.tmdbId,
            name: "",
            overview: nil,
            stillPath: nil,
            episodeNumber: episodeNumber,
            seasonNumber: seasonNumber,
            runtime: nil,
            voteAverage: 0
        )
    }

    var body: some View {
        Button {
            onSelect(.init(mediaTitle: displayTitle, isMovie: item.isMovie, selectedEpisode: selectedEpisode, tmdbId: item.tmdbId))
        } label: {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .overlay(
                        Group {
                            if let backdropURL {
                                AsyncImage(url: backdropURL) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    } else {
                                        backdropPlaceholder
                                    }
                                }
                            } else {
                                backdropPlaceholder
                            }
                        },
                        alignment: .center
                    )
                    .clipped()
                    .frame(width: cardWidth, height: cardHeight)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black.opacity(0.3), location: 0.4),
                        .init(color: .black.opacity(0.85), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 6) {
                    Spacer()

                    HStack(alignment: .bottom, spacing: 8) {
                        if let logoURL {
                            AsyncImage(url: logoURL) { phase in
                                if case .success(let image) = phase {
                                    image
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(maxWidth: 140, maxHeight: 40, alignment: .leading)
                                } else {
                                    titleText
                                }
                            }
                        } else {
                            titleText
                        }

                        Spacer()

                        if !item.isMovie, let season = item.seasonNumber, let episode = item.episodeNumber {
                            Text("S\(season) E\(episode)")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }

                    HStack(spacing: 8) {
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.white.opacity(0.3))
                                    .frame(height: 4)

                                RoundedRectangle(cornerRadius: 3)
                                    .fill(HoshiPalette.uiAccent)
                                    .frame(width: geometry.size.width * item.progress, height: 4)
                            }
                        }
                        .frame(height: 4)

                        Text(item.remainingTime)
                            .font(.caption2)
                            .fontWeight(.medium)
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize()
                    }
                }
                .padding(12)
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onShowDetails(mediaCardItemForLogo)
            } label: {
                Label("Dettagli", systemImage: "info.circle")
            }

            Button {
                markAsCompleted()
            } label: {
                Label("Segna come Completato", systemImage: "checkmark.circle")
            }

            Button(role: .destructive) {
                resetProgress()
            } label: {
                Label("Resetta i Progressi", systemImage: "arrow.counterclockwise")
            }
        }
        .task {
            await loadMediaDetails()
        }
    }

    private func markAsCompleted() {
        if item.isMovie {
            ProgressManager.shared.markMovieAsWatched(movieId: item.tmdbId, title: item.title)
        } else if let seasonNumber = item.seasonNumber, let episodeNumber = item.episodeNumber {
            ProgressManager.shared.markEpisodeAsWatched(showId: item.tmdbId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        }
    }

    private func resetProgress() {
        if item.isMovie {
            ProgressManager.shared.resetMovieProgress(movieId: item.tmdbId, title: item.title)
        } else if let seasonNumber = item.seasonNumber, let episodeNumber = item.episodeNumber {
            ProgressManager.shared.resetEpisodeProgress(showId: item.tmdbId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        }
    }

    @ViewBuilder
    private var titleText: some View {
        Text(title)
            .font(.subheadline)
            .fontWeight(.bold)
            .foregroundStyle(.white)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
    }

    @ViewBuilder
    private var backdropPlaceholder: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color.gray.opacity(0.4), Color.gray.opacity(0.2)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                Image(systemName: item.isMovie ? "film" : "tv")
                    .font(.title)
                    .foregroundStyle(.gray.opacity(0.5))
            )
    }

    private func loadMediaDetails() async {
        guard !isLoaded else { return }

        do {
            if item.isMovie {
                async let detailTask = TMDBService.shared.movieDetail(id: item.tmdbId)
                async let logoTask = TMDBService.shared.titleLogoURL(for: mediaCardItemForLogo)
                let (detail, logo) = try await (detailTask, logoTask)
                await MainActor.run {
                    self.title = detail.title
                    self.backdropURL = detail.fullBackdropURL ?? detail.fullPosterURL
                    self.logoURL = logo
                    self.isLoaded = true
                }
            } else {
                async let detailTask = TMDBService.shared.tvShowDetail(id: item.tmdbId)
                async let logoTask = TMDBService.shared.titleLogoURL(for: mediaCardItemForLogo)
                let (detail, logo) = try await (detailTask, logoTask)
                await MainActor.run {
                    self.title = detail.name
                    self.backdropURL = detail.fullBackdropURL ?? detail.fullPosterURL
                    self.logoURL = logo
                    self.isLoaded = true
                }
            }
        } catch {
            await MainActor.run {
                self.title = item.isMovie ? "Film" : "Serie TV"
                self.isLoaded = true
            }
        }
    }
}
