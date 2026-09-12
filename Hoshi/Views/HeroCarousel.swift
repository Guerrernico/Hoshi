//
//  HeroCarousel.swift
//  Hoshi
//
//  Faithful port of Eclipse's home hero: the "stretchy" backdrop
//  (StretchyHeaderView), the bottom gradient, and the title/metadata/rating
//  overlay (HomeView's experimental hero content) — minus the overview
//  paragraph, which Hoshi doesn't show. Dimensions match Eclipse's
//  "cinematic" preset exactly.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct HeroCarousel: View {
    let items: [MediaCardItem]
    @State private var selection = 0

    /// Eclipse's ExperimentalMediaDesignMetrics.homeHeroHeight, cinematic preset.
    private var heroHeight: CGFloat {
#if canImport(UIKit)
        if UIDevice.current.userInterfaceIdiom == .pad {
            return 780
        }
        let screenHeight = UIScreen.main.bounds.height
        return min(max(screenHeight * 0.86, 640), 820)
#else
        return 780
#endif
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HeroCard(item: item, heroHeight: heroHeight)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
        .frame(height: heroHeight)
    }
}

/// Ported from Eclipse's StretchyHeaderView: reads its own position in global
/// coordinates so pulling the scroll view down grows (rather than reveals
/// empty space above) the backdrop.
private struct StretchyBackdrop: View {
    let url: URL?
    let headerHeight: CGFloat

    var body: some View {
        GeometryReader { geometry in
            let deltaY = geometry.frame(in: .global).minY
            let height = headerHeight + max(0, deltaY)
            let offset = min(0, -deltaY)

            Color.clear
                .overlay(
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.08)
                        }
                    }
                )
                .clipped()
                .frame(height: height)
                .offset(y: offset)
        }
        .frame(height: headerHeight)
    }
}

private struct HeroCard: View {
    let item: MediaCardItem
    let heroHeight: CGFloat

    /// Eclipse's ExperimentalMediaDesignMetrics.heroBottomFadeHeight, cinematic preset.
    private let bottomFadeHeight: CGFloat = 520

    var body: some View {
        ZStack(alignment: .bottom) {
            StretchyBackdrop(url: item.fullBackdropURL ?? item.fullPosterURL, headerHeight: heroHeight)

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.26), location: 0.18),
                    .init(color: .black.opacity(0.72), location: 0.58),
                    .init(color: .black.opacity(1.0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: bottomFadeHeight)
            .allowsHitTesting(false)

            heroContent
        }
        .frame(height: heroHeight)
        .clipped()
    }

    private var heroContent: some View {
        VStack(spacing: 10) {
            Text(item.title)
                .font(.system(size: 40, weight: .heavy))
                .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 4)
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            Text(metadataLine)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .shadow(color: .black.opacity(0.7), radius: 8, x: 0, y: 3)

            if let voteAverage = item.voteAverage, voteAverage > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.yellow)
                    Text(String(format: "%.1f", voteAverage))
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.bottom, 48)
    }

    private var metadataLine: String {
        let kind = item.mediaType == .movie ? "Film" : "Serie TV"
        guard let year = item.year else { return kind }
        return "\(year) \u{00B7} \(kind)"
    }
}
