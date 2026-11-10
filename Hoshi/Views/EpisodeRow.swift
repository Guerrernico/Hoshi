//
//  EpisodeRow.swift
//  Hoshi
//
//  Adapted from LunaNew's EpisodeCell (vertical layout). Watched episodes
//  get the same dark overlay LunaNew uses, refreshed on appear and whenever
//  ProgressManager saves (so it updates right after playback, not just on
//  the next full screen load).
//

import SwiftUI

struct EpisodeRow: View {
    let episode: TMDBEpisode
    let showId: Int
    let showTitle: String
    /// Set by MediaDetailView — opens the module search sheet in download
    /// mode for this exact episode. Optional so previews/other call sites
    /// don't have to wire it up.
    var onDownload: (() -> Void)? = nil

    // Not @StateObject/@ObservedObject: DownloadManager republishes `items`
    // on every single byte-progress tick of ANY active download, and
    // observing it live would re-render every EpisodeRow in the list that
    // often — which was stealing taps from a contextMenu open on a
    // different row mid-download. Refreshed manually below, only when the
    // status actually changes.
    private let downloadManager = DownloadManager.shared
    @State private var isWatched = false
    @State private var episodeProgress: Double = 0.0
    @State private var downloadItem: DownloadItem?

    /// Hides "Segna tutti i Precedenti come Visti" only for the very first
    /// episode of the whole series — every other episode has something
    /// earlier that could be marked watched.
    private var isVerySeriesPremiere: Bool {
        episode.seasonNumber == 1 && episode.episodeNumber == 1
    }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: episode.fullStillURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(16 / 9, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "tv")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(width: 120, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                if episodeProgress > 0 && episodeProgress < 0.95 {
                    ProgressView(value: episodeProgress)
                        .progressViewStyle(LinearProgressViewStyle(tint: HoshiPalette.uiAccent))
                        .frame(height: 3)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                }
            }
            .overlay(alignment: .topTrailing) {
                downloadBadge
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Episodio \(episode.episodeNumber)")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(.gray)

                    Spacer()

                    if episode.voteAverage > 0 || !episode.runtimeFormatted.isEmpty {
                        HStack(spacing: 2) {
                            if episode.voteAverage > 0 {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.yellow)
                                Text(String(format: "%.1f", episode.voteAverage))
                                    .font(.caption2)
                                    .foregroundStyle(.white)
                            }
                            if !episode.runtimeFormatted.isEmpty {
                                if episode.voteAverage > 0 {
                                    Text("\u{00B7}")
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                }
                                Text(episode.runtimeFormatted)
                                    .font(.caption2)
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                }

                if !episode.name.isEmpty {
                    Text(episode.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.caption)
                        .foregroundStyle(.gray)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .hoshiFrostedBackground()
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.black.opacity(isWatched ? 0.6 : 0))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
        .onAppear {
            refreshWatchedStatus()
            refreshDownloadItem()
        }
        .onReceive(NotificationCenter.default.publisher(for: .progressDataDidUpdate)) { _ in
            refreshWatchedStatus()
        }
        .onReceive(downloadManager.$items) { _ in
            refreshDownloadItem()
        }
        .contextMenu {
            if !isVerySeriesPremiere {
                Button {
                    markPreviousAsWatched()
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

            // Shown whenever the episode has been opened at all — not just
            // once it's fully watched — so progress made partway through
            // can still be reset.
            if episodeProgress > 0 {
                Button(role: .destructive) {
                    resetProgress()
                } label: {
                    Label("Resetta i Progressi", systemImage: "arrow.counterclockwise")
                }
            }

            if let downloadItem {
                Button(role: .destructive) {
                    downloadManager.remove(id: downloadItem.id)
                } label: {
                    Label(
                        downloadItem.status == .completed ? "Elimina Download" : "Annulla Download",
                        systemImage: "trash"
                    )
                }
            } else if let onDownload {
                Button {
                    onDownload()
                } label: {
                    Label("Scarica Episodio", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    @ViewBuilder
    private var downloadBadge: some View {
        switch downloadItem?.status {
        case .completed:
            downloadBadgeIcon("checkmark.circle.fill", tint: HoshiPalette.uiAccent)
        case .downloading, .queued:
            ProgressView()
                .tint(.white)
                .padding(4)
                .background(.black.opacity(0.55), in: Circle())
                .padding(4)
        case .failed, .none:
            EmptyView()
        }
    }

    private func downloadBadgeIcon(_ systemImage: String, tint: Color) -> some View {
        Image(systemName: systemImage)
            .font(.caption)
            .foregroundStyle(tint)
            .padding(4)
            .background(.black.opacity(0.55), in: Circle())
            .padding(4)
    }

    private func refreshDownloadItem() {
        let item = downloadManager.item(tmdbId: showId, isMovie: false, seasonNumber: episode.seasonNumber, episodeNumber: episode.episodeNumber)
        if item?.id != downloadItem?.id || item?.status != downloadItem?.status {
            downloadItem = item
        }
    }

    private func refreshWatchedStatus() {
        isWatched = ProgressManager.shared.isEpisodeWatched(
            showId: showId,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
        episodeProgress = ProgressManager.shared.getEpisodeProgress(
            showId: showId,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
    }

    private func markAsCompleted() {
        ProgressManager.shared.markEpisodeAsWatched(
            showId: showId,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
        isWatched = true
        episodeProgress = 1.0
    }

    private func resetProgress() {
        ProgressManager.shared.resetEpisodeProgress(
            showId: showId,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
        isWatched = false
        episodeProgress = 0.0
    }

    private func markPreviousAsWatched() {
        Task {
            await ProgressManager.shared.markPreviousEpisodesAsWatched(
                showId: showId,
                showTitle: showTitle,
                seasonNumber: episode.seasonNumber,
                episodeNumber: episode.episodeNumber
            )
        }
    }
}
