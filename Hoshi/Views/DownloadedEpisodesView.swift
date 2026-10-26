//
//  DownloadedEpisodesView.swift
//  Hoshi
//
//  Reached from a top-right button on each library screen. A single
//  unified list, not split by Anime/Film e Serie TV: unlike the library
//  (where the user deliberately keeps two separate destinations), nothing
//  actually records that distinction for a download — LibraryKind is a
//  manual per-item choice, not a fact about the TMDB title itself, so there
//  would be nothing but the isMovie flag to sort by, which doesn't separate
//  anime from other TV shows anyway.
//
//  Backed by DownloadManager (see Hoshi/Downloads/) — active/failed items
//  up top, completed ones below grouped by title, tap a completed one to
//  play it straight from disk.
//

import SwiftUI

struct DownloadedEpisodesView: View {
    @StateObject private var downloadManager = DownloadManager.shared
    @State private var activePlayback: HoshiPlaybackRequest?
    @State private var playingItem: DownloadItem?

    private var activeItems: [DownloadItem] {
        downloadManager.items
            .filter { $0.status == .downloading || $0.status == .queued }
            .sorted { $0.dateAdded > $1.dateAdded }
    }

    private var failedItems: [DownloadItem] {
        downloadManager.items.filter { $0.status == .failed }.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var completedGroups: [(title: String, items: [DownloadItem])] {
        let completed = downloadManager.items.filter { $0.status == .completed }
        let grouped = Dictionary(grouping: completed, by: \.mediaTitle)
        return grouped
            .map { title, items in
                (title: title, items: items.sorted {
                    ($0.seasonNumber ?? 0, $0.episodeNumber ?? 0) < ($1.seasonNumber ?? 0, $1.episodeNumber ?? 0)
                })
            }
            .sorted { lhs, rhs in
                let lhsDate = lhs.items.map(\.dateAdded).max() ?? .distantPast
                let rhsDate = rhs.items.map(\.dateAdded).max() ?? .distantPast
                return lhsDate > rhsDate
            }
    }

    var body: some View {
        ZStack {
            HoshiBackground()

            if downloadManager.items.isEmpty {
                ContentUnavailableCompat(
                    systemImage: "arrow.down.circle",
                    title: "Nessun episodio scaricato",
                    message: "I film e gli episodi che scarichi compariranno qui."
                )
            } else {
                List {
                    if !activeItems.isEmpty {
                        Section("In corso") {
                            ForEach(activeItems) { item in
                                DownloadRow(item: item, onPlay: nil, onRemove: { downloadManager.remove(id: item.id) })
                            }
                        }
                    }

                    if !failedItems.isEmpty {
                        Section("Non riusciti") {
                            ForEach(failedItems) { item in
                                DownloadRow(
                                    item: item,
                                    onPlay: nil,
                                    onRemove: { downloadManager.remove(id: item.id) },
                                    onRetry: { downloadManager.retry(id: item.id) }
                                )
                            }
                        }
                    }

                    ForEach(completedGroups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.items) { item in
                                DownloadRow(
                                    item: item,
                                    onPlay: { play(item) },
                                    onRemove: { downloadManager.remove(id: item.id) }
                                )
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Episodi scaricati")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(item: $activePlayback) { request in
            HoshiVideoPlayerView(request: request, onStreamLoad: { [playingItem] direction in
                guard let playingItem else { return nil }
                switch direction {
                case .refetchCurrent:
                    return downloadManager.playbackRequest(for: playingItem)
                case .next:
                    guard let next = downloadManager.nextDownloadedEpisode(after: playingItem) else { return nil }
                    return downloadManager.playbackRequest(for: next)
                }
            })
        }
    }

    private func play(_ item: DownloadItem) {
        guard let request = downloadManager.playbackRequest(for: item) else { return }
        playingItem = item
        activePlayback = request
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let onPlay: (() -> Void)?
    let onRemove: () -> Void
    var onRetry: (() -> Void)? = nil

    private var subtitle: String {
        if let season = item.seasonNumber, let episode = item.episodeNumber {
            return "S\(season)E\(episode)" + (item.episodeTitle.map { " · \($0)" } ?? "")
        }
        return "Film"
    }

    private var statusText: String? {
        switch item.status {
        case .queued: return "In coda…"
        case .downloading: return "\(Int(item.progress * 100))%"
        case .failed: return item.errorMessage ?? "Download non riuscito"
        case .completed: return ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)
        }
    }

    var body: some View {
        Button {
            onPlay?()
        } label: {
            HStack(spacing: 12) {
                AsyncImage(url: item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.white.opacity(0.1))
                            .overlay(Image(systemName: item.isMovie ? "film" : "tv").foregroundStyle(.white.opacity(0.4)))
                    }
                }
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.mediaTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if item.status == .downloading || item.status == .queued {
                        ProgressView(value: item.progress)
                            .progressViewStyle(LinearProgressViewStyle(tint: HoshiPalette.uiAccent))
                    }

                    if let statusText {
                        Text(statusText)
                            .font(.caption2)
                            .foregroundStyle(item.status == .failed ? .red : .secondary)
                            .lineLimit(2)
                    }
                }

                Spacer()

                if item.status == .completed {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(item.status != .completed)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive, action: onRemove) {
                Label("Elimina", systemImage: "trash")
            }
            .tint(.red)
            if item.status == .failed, let onRetry {
                Button(action: onRetry) {
                    Label("Riprova", systemImage: "arrow.clockwise")
                }
                .tint(HoshiPalette.uiAccent)
            }
        }
    }
}

#Preview {
    NavigationStack {
        DownloadedEpisodesView()
    }
}
