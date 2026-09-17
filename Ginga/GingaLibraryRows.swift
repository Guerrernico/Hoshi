//
//  GingaLibraryRows.swift
//  Hoshi
//
//  The rows MangaLibraryView/ComicsLibraryView (and GingaLibraryFolderDetailView)
//  render for a saved title and a folder — same cover-left/info-right shape
//  as Hoshi/Library/LibraryEntryRow.swift and the same fanned-poster-stack
//  folder card as LibrarySubfolderRow.swift, just against GingaLibraryItem/
//  GingaLibraryFolder instead (no per-episode watched/progress info to show,
//  Ginga has no reading-progress tracking yet).
//

import SwiftUI

struct GingaLibraryEntryRow: View {
    let item: GingaLibraryItem
    let kind: GingaModuleKind

    @StateObject private var metadataCache = GingaMetadataCache.shared
    @StateObject private var readProgress = GingaReadProgressManager.shared

    private var info: GingaExtraInfo? { metadataCache.info(itemId: item.id, kind: kind) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: item.coverURL.flatMap(URL.init(string:))) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.1))
                        .overlay(Image(systemName: kind == .manga ? "book" : "text.book.closed").foregroundStyle(.white.opacity(0.4)))
                }
            }
            .frame(width: 70, height: 105)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let firstLine = info?.firstLineText {
                    Text(firstLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let statusLine = info?.statusLineText {
                    Text(statusLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if let totalChapters = item.totalChapters {
                    let readCount = readProgress.readChapters[item.id]?.count ?? 0
                    Text("\(readCount)/\(totalChapters) \(kind == .manga ? "capitoli letti" : "numeri letti")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let tagsLine = info?.tagsLineText {
                    Text(tagsLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .task { await metadataCache.load(itemId: item.id, kind: kind) }
    }
}

struct GingaLibrarySubfolderRow: View {
    let subfolder: GingaLibraryFolder
    let kind: GingaModuleKind

    private let posterWidth: CGFloat = 70
    private let posterHeight: CGFloat = 105
    private let revealWidth: CGFloat = 47
    private var badgeWidth: CGFloat { posterWidth }
    private let maxVisible = 4

    private var allItemsNewestFirst: [GingaLibraryItem] {
        subfolder.allItems.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var visibleItems: [GingaLibraryItem] {
        Array(allItemsNewestFirst.prefix(maxVisible))
    }

    private var remainingCount: Int {
        max(0, allItemsNewestFirst.count - maxVisible)
    }

    private var contentWidth: CGFloat {
        if visibleItems.isEmpty {
            return posterWidth
        } else if remainingCount > 0 {
            return CGFloat(visibleItems.count) * revealWidth + badgeWidth
        } else {
            return CGFloat(visibleItems.count - 1) * revealWidth + posterWidth
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if visibleItems.isEmpty {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: posterWidth, height: posterHeight)
                    .overlay(Image(systemName: "folder").foregroundStyle(.white.opacity(0.4)))
            } else {
                if remainingCount > 0 {
                    remainingBadge
                        .offset(x: CGFloat(visibleItems.count) * revealWidth)
                }
                ForEach(Array(visibleItems.enumerated()).reversed(), id: \.element.id) { index, item in
                    posterCard(for: item)
                        .offset(x: CGFloat(index) * revealWidth)
                }
            }

            Text(subfolder.name)
                .font(.caption)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(6)
        }
        .frame(width: contentWidth, height: posterHeight, alignment: .leading)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func posterCard(for item: GingaLibraryItem) -> some View {
        AsyncImage(url: item.coverURL.flatMap(URL.init(string:))) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .overlay(Image(systemName: kind == .manga ? "book" : "text.book.closed").foregroundStyle(.white.opacity(0.4)))
            }
        }
        .frame(width: posterWidth, height: posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 3, x: 1, y: 1)
    }

    private var remainingBadge: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.white.opacity(0.1))
            .frame(width: badgeWidth, height: posterHeight)
            .overlay(
                Text("+\(remainingCount)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
            )
    }
}
