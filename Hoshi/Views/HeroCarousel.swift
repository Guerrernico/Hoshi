//
//  HeroCarousel.swift
//  Hoshi
//
//  Swipeable hero banner for the trending-this-week titles, full-bleed and
//  large like Eclipse's home hero, with the system page-dot indicator at
//  the bottom of the frame.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct HeroCarousel: View {
    let items: [MediaCardItem]
    @State private var selection = 0

    private var heroHeight: CGFloat {
#if canImport(UIKit)
        let screenHeight = UIScreen.main.bounds.height
#else
        let screenHeight: CGFloat = 800
#endif
        return min(max(screenHeight * 0.72, 560), 780)
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HeroCard(item: item)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
        .frame(height: heroHeight)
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
                    .init(color: .black.opacity(0.88), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let year = item.year {
                    Text(year)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity)
    }
}
