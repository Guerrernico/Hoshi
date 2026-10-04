//
//  MediaRow.swift
//  Hoshi
//
//  A titled, horizontally scrolling row for a Discover category. Follows
//  Eclipse's Home-row rule: the row shows landscape cards (TMDB's 16:9
//  backdrop still) only when every title in it has a backdrop — otherwise
//  the whole row stays poster cards, so a vertical poster is never cropped
//  into a landscape frame. Search results keep using SearchResultCard's
//  posters everywhere; this is only for these browse rows.
//

import SwiftUI

struct MediaRow: View {
    let title: String
    let items: [MediaCardItem]
    var onSelect: (MediaCardItem) -> Void = { _ in }

    private var usesLandscapeCards: Bool {
        items.allSatisfy { $0.fullBackdropURL != nil }
    }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(items) { item in
                            cardView(for: item)
                                .onTapGesture { onSelect(item) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private func cardView(for item: MediaCardItem) -> some View {
        if usesLandscapeCards {
            BackdropCard(item: item)
        } else {
            SearchResultCard(item: item)
                .frame(width: 120)
        }
    }
}

private struct BackdropCard: View {
    let item: MediaCardItem

    private let cardWidth: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: item.fullBackdropURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(16 / 9, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: item.mediaType == .movie ? "film" : "tv")
                            .foregroundStyle(.white.opacity(0.4))
                            .font(.system(size: 28))
                    }
                }
            }
            .frame(width: cardWidth, height: cardWidth * 9 / 16)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(item.title)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(1)
                .foregroundStyle(.white)
                .frame(width: cardWidth, alignment: .leading)
        }
    }
}
