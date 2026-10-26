//
//  TrailerRow.swift
//  Hoshi
//
//  Same horizontally-scrolling-row shape as MediaRow, but for Discover's
//  "Ultimi trailer" row — each poster carries a play-symbol overlay so
//  these read as "tap to watch the trailer", not "tap to open details"
//  like every other Discover row.
//

import SwiftUI

struct TrailerRow: View {
    let title: String
    let items: [TrailerCardItem]
    var onSelect: (TrailerCardItem) -> Void = { _ in }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(items) { trailer in
                            TrailerCard(trailer: trailer)
                                .onTapGesture { onSelect(trailer) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

private struct TrailerCard: View {
    let trailer: TrailerCardItem

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                AsyncImage(url: trailer.item.fullPosterURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(2 / 3, contentMode: .fill)
                    default:
                        ZStack {
                            Color.white.opacity(0.08)
                            Image(systemName: trailer.item.mediaType == .movie ? "film" : "tv")
                                .foregroundStyle(.white.opacity(0.4))
                                .font(.system(size: 28))
                        }
                    }
                }
                .frame(height: 180)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                Image(systemName: "play.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.white)
                    .shadow(radius: 6)
            }
            .frame(width: 120)

            Text(trailer.item.title)
                .font(.caption)
                .fontWeight(.medium)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 34)
                .foregroundStyle(.white)
        }
        .frame(width: 120)
    }
}
