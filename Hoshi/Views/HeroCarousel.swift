//
//  HeroCarousel.swift
//  Hoshi
//
//  Faithful port of Eclipse's home hero: the "stretchy" backdrop
//  (StretchyHeaderView), the crossfade-on-swipe hero content swap (HomeView's
//  heroSectionBody — a single view whose content changes with a fade
//  transition, not a horizontally-sliding page), and the title/metadata/
//  rating overlay — minus the overview paragraph, which Hoshi doesn't show.
//  Dimensions match Eclipse's "compact" preset (shorter than "cinematic" so
//  the search bar below fits on screen without scrolling).
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct HeroCarousel: View {
    let items: [MediaCardItem]
    var onSelect: (MediaCardItem) -> Void = { _ in }
    @State private var currentIndex = 0
    @State private var autoAdvanceTask: Task<Void, Never>?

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

    var body: some View {
        Group {
            if items.isEmpty {
                Color.clear
            } else {
                heroBody
            }
        }
    }

    private var heroBody: some View {
        GeometryReader { geometry in
            let deltaY = geometry.frame(in: .global).minY
            let stretchedHeight = heroHeight + max(0, deltaY)
            let stretchOffset = min(0, -deltaY)

            HeroCard(item: items[currentIndex], cardHeight: stretchedHeight)
                .id(items[currentIndex].id)
                .transition(.opacity)
                .frame(height: stretchedHeight)
                .offset(y: stretchOffset)
                .contentShape(Rectangle())
                .onTapGesture { onSelect(items[currentIndex]) }
                .simultaneousGesture(swipeGesture)
        }
        .frame(height: heroHeight)
        .overlay(alignment: .bottom) {
            if items.count > 1 {
                pageDots.padding(.bottom, 16)
            }
        }
        // DiscoverView's own ScrollView only ignores the top safe area (so
        // the rest of its content — search bar, grids — keeps normal side
        // margins); in portrait the side safe area is 0 anyway so this went
        // unnoticed, but in landscape it's what was leaving the hero short
        // of the actual screen edges on both sides.
        .ignoresSafeArea(edges: .horizontal)
        .onAppear { scheduleAutoAdvance() }
        .onDisappear { autoAdvanceTask?.cancel() }
    }

    /// Advances to the next item on its own every 10s; any advance —
    /// automatic or from a manual swipe, since both go through `advance(_:)`
    /// — restarts this timer, so a manual swipe doesn't get immediately
    /// followed by an unwanted automatic one.
    private func scheduleAutoAdvance() {
        autoAdvanceTask?.cancel()
        guard items.count > 1 else { return }
        autoAdvanceTask = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { advance(1) }
        }
    }

    /// Same thresholds as Eclipse's heroCarouselSwipeGesture: a horizontal
    /// drag of at least 54pt that's clearly more horizontal than vertical.
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 28, coordinateSpace: .local)
            .onEnded { value in
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(horizontal) > 54, abs(horizontal) > abs(vertical) * 1.2 else { return }
                advance(horizontal < 0 ? 1 : -1)
            }
    }

    /// Crossfade duration for the hero swap — a deliberate dissolve rather
    /// than a quick cut, per how this carousel is meant to read.
    private static let crossfadeDuration = 1.0

    private func advance(_ direction: Int) {
        guard !items.isEmpty else { return }
        // The transition only actually crossfades when the identity change it
        // causes (`.id(items[currentIndex].id)` above) happens inside an
        // explicit `withAnimation` — an implicit `.animation(_:value:)` on the
        // same view is not reliably honored for insertion/removal transitions.
        withAnimation(.easeInOut(duration: Self.crossfadeDuration)) {
            currentIndex = (currentIndex + direction + items.count) % items.count
        }
        scheduleAutoAdvance()
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                Circle()
                    .fill(Color.white.opacity(index == currentIndex ? 0.95 : 0.4))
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
            Color.clear
                .overlay(
                    AsyncImage(url: item.fullBackdropURL ?? item.fullPosterURL) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.08)
                        }
                    },
                    alignment: .center
                )
                .clipped()
                .frame(maxWidth: .infinity)
                .frame(height: cardHeight)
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
