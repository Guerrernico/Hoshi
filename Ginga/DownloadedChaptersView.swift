//
//  DownloadedChaptersView.swift
//  Hoshi
//
//  Reached from a top-right button on both Ginga library screens (Manga
//  and Comics) — same placement/icon as Hoshi's own DownloadedEpisodesView
//  and, like that one, a single unified list rather than split by kind:
//  nothing about a chapter download is more "manga" or "comics"-shaped
//  than the video side's own movie/show split already isn't.
//
//  Backed by MangaDownloadManager — active/failed items up top, completed
//  ones below grouped by title, tap a completed one to read it straight
//  from disk. Opening one hands MangaReaderView every downloaded chapter
//  of that title (not just the one tapped), so its own prev/next arrows
//  page through the rest of what's downloaded, same offline "next
//  episode" idea as the video side's downloads view.
//

import SwiftUI

struct DownloadedChaptersView: View {
    @StateObject private var downloadManager = MangaDownloadManager.shared
    @State private var readerTarget: DownloadedChapterTarget?

    private var activeItems: [MangaDownloadItem] {
        downloadManager.items
            .filter { $0.status == .downloading || $0.status == .queued }
            .sorted { $0.dateAdded > $1.dateAdded }
    }

    private var failedItems: [MangaDownloadItem] {
        downloadManager.items.filter { $0.status == .failed }.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var completedGroups: [(title: String, items: [MangaDownloadItem])] {
        let completed = downloadManager.items.filter { $0.status == .completed }
        let grouped = Dictionary(grouping: completed, by: \.mangaTitle)
        return grouped
            .map { title, items in (title: title, items: items.sorted { $0.chapterNumber < $1.chapterNumber }) }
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
                    title: "Nessun capitolo scaricato",
                    message: "I capitoli che scarichi compariranno qui."
                )
            } else {
                List {
                    if !activeItems.isEmpty {
                        Section("In corso") {
                            ForEach(activeItems) { item in
                                ChapterDownloadRow(item: item, onOpen: nil, onRemove: { downloadManager.remove(id: item.id) })
                            }
                        }
                    }

                    if !failedItems.isEmpty {
                        Section("Non riusciti") {
                            ForEach(failedItems) { item in
                                ChapterDownloadRow(
                                    item: item,
                                    onOpen: nil,
                                    onRemove: { downloadManager.remove(id: item.id) },
                                    onRetry: { downloadManager.retry(id: item.id) }
                                )
                            }
                        }
                    }

                    ForEach(completedGroups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.items) { item in
                                ChapterDownloadRow(
                                    item: item,
                                    onOpen: { open(item, in: group.items) },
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
        .navigationTitle("Capitoli scaricati")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(item: $readerTarget) { target in
            MangaReaderView(
                itemId: target.itemId,
                kind: target.kind,
                mangaTitle: target.mangaTitle,
                coverURL: target.coverURL,
                chapters: target.chapters,
                startChapterNumber: target.startChapterNumber,
                startSource: target.startSource
            )
        }
    }

    private func open(_ item: MangaDownloadItem, in groupItems: [MangaDownloadItem]) {
        let placeholderSource = MangaChapterSource(origin: .downloaded, sourceName: "Scaricato")
        let chapters = groupItems.map { (number: $0.chapterNumber, sources: [placeholderSource]) }
        readerTarget = DownloadedChapterTarget(
            itemId: item.itemId,
            kind: item.kind,
            mangaTitle: item.mangaTitle,
            coverURL: item.coverURL,
            chapters: chapters,
            startChapterNumber: item.chapterNumber,
            startSource: placeholderSource
        )
    }
}

private struct DownloadedChapterTarget: Identifiable {
    let id = UUID()
    let itemId: Int
    let kind: GingaModuleKind
    let mangaTitle: String
    let coverURL: String?
    let chapters: [(number: Double, sources: [MangaChapterSource])]
    let startChapterNumber: Double
    let startSource: MangaChapterSource
}

private struct ChapterDownloadRow: View {
    let item: MangaDownloadItem
    let onOpen: (() -> Void)?
    let onRemove: () -> Void
    var onRetry: (() -> Void)? = nil

    private var subtitle: String {
        (item.kind == .manga ? "Capitolo " : "Numero ") + formattedNumber(item.chapterNumber)
    }

    private var statusText: String? {
        switch item.status {
        case .queued: return "In coda…"
        case .downloading: return item.totalPages > 0 ? "\(item.downloadedPages)/\(item.totalPages) pagine" : "Preparazione…"
        case .failed: return item.errorMessage ?? "Download non riuscito"
        case .completed: return "\(item.totalPages) pagine"
        }
    }

    var body: some View {
        Button {
            onOpen?()
        } label: {
            HStack(spacing: 12) {
                AsyncImage(url: item.coverURL.flatMap(URL.init(string:))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.white.opacity(0.1))
                            .overlay(Image(systemName: item.kind == .manga ? "book" : "text.book.closed").foregroundStyle(.white.opacity(0.4)))
                    }
                }
                .frame(width: 56, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.mangaTitle)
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
                    Image(systemName: "book.circle.fill")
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

    private func formattedNumber(_ number: Double) -> String {
        number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
    }
}

#Preview {
    NavigationStack {
        DownloadedChaptersView()
    }
}
