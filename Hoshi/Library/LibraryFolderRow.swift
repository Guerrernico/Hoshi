//
//  LibraryFolderRow.swift
//  Hoshi
//
//  The folder card the user asked for by reference photo: name above, then
//  its contents as a fanned stack of posters — the newest addition sits
//  fully visible at the left/front, and every older item is pushed one
//  position further right and further behind it as new items get added.
//  Items from this folder's own list and every one of its subfolders are
//  pooled together for this preview (LibraryFolder.allItems).
//

import SwiftUI

struct LibraryFolderRow: View {
    let folder: LibraryFolder

    private let posterWidth: CGFloat = 96
    private let posterHeight: CGFloat = 144
    /// Each subsequent poster shows 2/3 of itself, with only the remaining
    /// 1/3 covered by the one in front of it — matching the reference photo.
    private let revealWidth: CGFloat = 64
    /// Same width as a real poster and fully uncovered — the "+N" slot
    /// should read as its own card, not a narrow strip squeezed in after
    /// the others.
    private var badgeWidth: CGFloat { posterWidth }
    private let maxVisible = 4

    private var allItemsNewestFirst: [LibraryItem] {
        folder.allItems.sorted { $0.dateAdded > $1.dateAdded }
    }

    private var visibleItems: [LibraryItem] {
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
        VStack(alignment: .leading, spacing: 10) {
            Text(folder.name)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)

            ZStack(alignment: .leading) {
                if visibleItems.isEmpty {
                    emptyPreview
                } else {
                    // Drawn first (bottom of the stack) so the last real poster —
                    // like every poster before it covering the one after it —
                    // sits on top of the badge's leading edge instead of the
                    // badge covering the poster.
                    if remainingCount > 0 {
                        remainingBadge
                            .offset(x: CGFloat(visibleItems.count) * revealWidth)
                    }
                    ForEach(Array(visibleItems.enumerated()).reversed(), id: \.element.id) { index, item in
                        posterCard(for: item)
                            .offset(x: CGFloat(index) * revealWidth)
                    }
                }
            }
            .frame(width: contentWidth, height: posterHeight, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var emptyPreview: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.white.opacity(0.08))
            .frame(width: posterWidth, height: posterHeight)
            .overlay(
                Image(systemName: "folder")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.4))
            )
    }

    @ViewBuilder
    private func posterCard(for item: LibraryItem) -> some View {
        AsyncImage(url: item.posterPath.flatMap { URL(string: "\(TMDBService.posterImageBaseURL)\($0)") }) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.1))
                    .overlay(
                        Image(systemName: item.isMovie ? "film" : "tv")
                            .foregroundStyle(.white.opacity(0.4))
                    )
            }
        }
        .frame(width: posterWidth, height: posterHeight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.black.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 4, x: 2, y: 2)
    }

    private var remainingBadge: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.white.opacity(0.1))
            .frame(width: badgeWidth, height: posterHeight)
            .overlay(
                Text("+\(remainingCount)")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.8))
            )
    }
}
