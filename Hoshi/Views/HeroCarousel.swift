//
//  HeroCarousel.swift
//  Hoshi
//
//  Faithful port of Eclipse's home hero: the "stretchy" backdrop
//  (StretchyHeaderView), and the title/metadata/rating overlay (HomeView's
//  experimental hero content) — minus the overview paragraph, which Hoshi
//  doesn't show. Dimensions match Eclipse's "cinematic" preset exactly.
//
//  Two things intentionally differ from a 1:1 port, both to fix bugs Eclipse
//  doesn't have because its hero isn't a paged carousel:
//  - The stretch-on-pull math lives on the carousel itself (one GeometryReader
//    driving the whole TabView), not inside each page, so it isn't fighting
//    the page view's own internal scrolling.
//  - Paging wraps around (last -> first, first -> last) via a padded item
//    list and custom page dots, since SwiftUI's page TabView doesn't loop.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct HeroCarousel: View {
    let items: [MediaCardItem]
    @State private var selection = 0
    @State private var displayedIndex = 0

    /// Eclipse's ExperimentalMediaDesignMetrics.homeHeroHeight, compact preset —
    /// shorter than cinematic so the search bar right below it fits on screen
    /// without scrolling.
    private var heroHeight: CGFloat {
#if canImport(UIKit)
        if UIDevice.current.userInterfaceIdiom == .pad {
            return 640
        }
        let screenHeight = UIScreen.main.bounds.height
        return min(max(screenHeight * 0.68, 560), 720)
#else
        return 640
#endif
    }

    private var isLooping: Bool { items.count > 1 }

    /// [last, item0, item1, ..., itemN-1, first] so swiping past either end
    /// wraps around instead of stopping.
    private var loopedItems: [MediaCardItem] {
        guard isLooping, let first = items.first, let last = items.last else { return items }
        return [last] + items + [first]
    }

    var body: some View {
        GeometryReader { geometry in
            let deltaY = geometry.frame(in: .global).minY
            let stretchedHeight = heroHeight + max(0, deltaY)
            let stretchOffset = min(0, -deltaY)

            TabView(selection: $selection) {
                ForEach(Array(loopedItems.enumerated()), id: \.offset) { index, item in
                    HeroCard(item: item, cardHeight: stretchedHeight)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: stretchedHeight)
            .offset(y: stretchOffset)
            .onChange(of: selection) { newValue in
                updateDisplayedIndex(for: newValue)
                snapAfterLoopIfNeeded(newValue)
            }
        }
        .frame(height: heroHeight)
        .onAppear {
            selection = isLooping ? 1 : 0
            displayedIndex = 0
        }
        .overlay(alignment: .bottom) {
            if items.count > 1 {
                pageDots.padding(.bottom, 16)
            }
        }
    }

    private func updateDisplayedIndex(for loopedIndex: Int) {
        guard isLooping else {
            displayedIndex = loopedIndex
            return
        }
        if loopedIndex == 0 {
            displayedIndex = items.count - 1
        } else if loopedIndex == loopedItems.count - 1 {
            displayedIndex = 0
        } else {
            displayedIndex = loopedIndex - 1
        }
    }

    /// After the swipe settles on a sentinel page, silently jump to the
    /// matching real page with no animation, so the loop is invisible.
    private func snapAfterLoopIfNeeded(_ loopedIndex: Int) {
        guard isLooping else { return }
        let jumpTarget: Int?
        if loopedIndex == 0 {
            jumpTarget = items.count
        } else if loopedIndex == loopedItems.count - 1 {
            jumpTarget = 1
        } else {
            jumpTarget = nil
        }

        guard let jumpTarget else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                selection = jumpTarget
            }
        }
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index == displayedIndex ? 0.95 : 0.4))
                    .frame(width: 7, height: 7)
            }
        }
    }
}

private struct HeroCard: View {
    let item: MediaCardItem
    let cardHeight: CGFloat
    @State private var logoURL: URL?

    var body: some View {
        ZStack(alignment: .bottom) {
            AsyncImage(url: item.fullBackdropURL ?? item.fullPosterURL) { phase in
                if case .success(let image) = phase {
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.08)
                }
            }
            .frame(maxWidth: .infinity, minHeight: cardHeight, maxHeight: cardHeight)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.6),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.5), location: 0.78),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            heroContent
        }
        .frame(height: cardHeight)
        .clipped()
        .task(id: item.id) {
            logoURL = await TMDBService.shared.titleLogoURL(for: item)
        }
    }

    private var heroContent: some View {
        VStack(spacing: 10) {
            titleArtwork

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

    /// The title's official artwork (the stylized logo TMDB has on file for it),
    /// falling back to plain text while it loads or when none exists.
    @ViewBuilder
    private var titleArtwork: some View {
        if let logoURL {
            AsyncImage(url: logoURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 334, maxHeight: 132)
                        .shadow(color: .black.opacity(0.55), radius: 8, x: 0, y: 4)
                default:
                    titleText
                }
            }
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(item.title)
            .font(.system(size: 40, weight: .heavy))
            .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 4)
            .foregroundStyle(.white)
            .lineLimit(2)
            .multilineTextAlignment(.center)
    }
}
