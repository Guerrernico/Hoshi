//
//  SearchResultCard.swift
//  Hoshi
//
//  Poster card shared by search results and the Discover browse rows.
//

import SwiftUI

struct SearchResultCard: View {
    let item: MediaCardItem

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: item.fullPosterURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(2 / 3, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: item.mediaType == .movie ? "film" : "tv")
                            .foregroundStyle(.white.opacity(0.4))
                            .font(.system(size: 28))
                    }
                }
            }
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(item.title)
                .font(.caption)
                .fontWeight(.medium)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 34)
                .foregroundStyle(.white)
        }
    }
}
