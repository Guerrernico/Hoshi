//
//  SearchResultCard.swift
//  Hoshi
//

import SwiftUI

struct SearchResultCard: View {
    let result: TMDBSearchResult

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: result.fullPosterURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(2 / 3, contentMode: .fill)
                default:
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: result.isMovie ? "film" : "tv")
                            .foregroundStyle(.white.opacity(0.4))
                            .font(.system(size: 28))
                    }
                }
            }
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(result.displayTitle)
                .font(.caption)
                .fontWeight(.medium)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: 34)
                .foregroundStyle(.white)
        }
    }
}
