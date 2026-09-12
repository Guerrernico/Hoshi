//
//  HeroCarousel.swift
//  Hoshi
//
//  Swipeable hero banner for the trending-this-week titles, with the
//  system page-dot indicator at the bottom of the frame.
//

import SwiftUI

struct HeroCarousel: View {
    let items: [MediaCardItem]
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HeroCard(item: item)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
        .frame(height: 420)
    }
}

private struct HeroCard: View {
    let item: MediaCardItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: item.fullBackdropURL ?? item.fullPosterURL) { phase in
                if case .success(let image) = phase {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.35), location: 0.55),
                    .init(color: .black.opacity(0.85), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let year = item.year {
                    Text(year)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 34)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
    }
}
