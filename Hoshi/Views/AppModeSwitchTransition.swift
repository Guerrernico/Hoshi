//
//  AppModeSwitchTransition.swift
//  Hoshi
//
//  Ported from Eclipse-main's own anime<->manga mode switch (SoraApp.swift —
//  there called Kanzen/"reader mode" vs Eclipse/"media mode"): a circular
//  wipe that grows or erases from wherever the switch button was tapped,
//  plus a particle burst radiating from that same point.
//
//  Eclipse always keeps its Kanzen (manga/reader) view on top (zIndex 1)
//  carrying the animated wipe for BOTH directions, while its Eclipse (media)
//  view underneath never animates its own opacity (zIndex 0, always fully
//  visible) — that asymmetry is what makes one pair of transitions look
//  right switching either way: entering manga, the wipe grows to reveal it
//  over the static anime view beneath; leaving manga, the wipe erases it
//  from the same point, uncovering the (already fully visible) anime view
//  underneath. Hoshi mirrors that exactly: MangaComicsRootView plays the
//  wave transition, ContentView stays static.
//
//  Not ported: Eclipse's `modeSwitchAnimationEnabled` settings toggle and
//  its Reduce Motion opacity-fade fallback for the mask modifiers — the
//  burst overlay below still checks Reduce Motion, but the wave modifiers
//  always run since Hoshi has no equivalent settings screen to host a
//  toggle in and this wasn't asked for.
//

import SwiftUI

// MARK: - Tap-origin capture

/// Reports the tapped switch button's own frame (read via `.background(GeometryReader)`
/// on the button) up to RootView, in the shared `AppModeManager.transitionCoordinateSpace`.
struct AppModeSwitchOriginPreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

// MARK: - Wave mask modifiers

private struct AppModeWaveRevealModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let origin: CGPoint?
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { proxy in
                let rootFrame = proxy.frame(in: .named(AppModeManager.transitionCoordinateSpace))
                let resolvedOrigin = origin.map {
                    CGPoint(x: $0.x - rootFrame.minX, y: $0.y - rootFrame.minY)
                } ?? CGPoint(x: 40, y: 60)
                let radius = waveCoverageRadius(from: resolvedOrigin, in: proxy.size)
                let diameter = max(4, radius * 2 * min(max(progress, 0), 1))

                Circle()
                    .frame(width: diameter, height: diameter)
                    .position(resolvedOrigin)
            }
            .ignoresSafeArea()
        }
    }
}

private struct AppModeWaveCutoutModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let origin: CGPoint?
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { proxy in
                let rootFrame = proxy.frame(in: .named(AppModeManager.transitionCoordinateSpace))
                let resolvedOrigin = origin.map {
                    CGPoint(x: $0.x - rootFrame.minX, y: $0.y - rootFrame.minY)
                } ?? CGPoint(x: 40, y: 60)
                let radius = waveCoverageRadius(from: resolvedOrigin, in: proxy.size)
                let diameter = radius * 2 * min(max(progress, 0), 1)

                ZStack {
                    Rectangle()
                    Circle()
                        .frame(width: diameter, height: diameter)
                        .position(resolvedOrigin)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .ignoresSafeArea()
        }
    }
}

/// The static side of the switch — always fully visible, on both insertion
/// and removal, so only the manga wave transition carries the animation.
private struct AppModeKeepAliveModifier: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content.opacity(1)
    }
}

/// Diameter needed for a circle centered at `origin` to fully cover a
/// `size`-sized rect — reaches the farthest corner plus a small overshoot.
private func waveCoverageRadius(from origin: CGPoint, in size: CGSize) -> CGFloat {
    max(
        hypot(origin.x, origin.y),
        hypot(size.width - origin.x, origin.y),
        hypot(origin.x, size.height - origin.y),
        hypot(size.width - origin.x, size.height - origin.y)
    ) + 44
}

extension AnyTransition {
    /// Applied to MangaComicsRootView: grows a circular reveal from `origin`
    /// on insertion, erases a circular cutout from `origin` on removal.
    static func hoshiModeWave(origin: CGPoint?) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: AppModeWaveRevealModifier(progress: 0, origin: origin),
                identity: AppModeWaveRevealModifier(progress: 1, origin: origin)
            ),
            removal: .modifier(
                active: AppModeWaveCutoutModifier(progress: 1, origin: origin),
                identity: AppModeWaveCutoutModifier(progress: 0, origin: origin)
            )
        )
    }

    /// Applied to ContentView: no visual transition of its own — it just
    /// stays put while the manga view above it wipes in or out.
    static var hoshiModeStatic: AnyTransition {
        .modifier(
            active: AppModeKeepAliveModifier(progress: 1),
            identity: AppModeKeepAliveModifier(progress: 0)
        )
    }
}

// MARK: - Particle burst overlay

struct AppModeSwitchBurstOverlay: View {
    let burst: AppModeSwitchBurst
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var waveScale: CGFloat = 0.025
    @State private var waveOpacity = 0.82
    @State private var leadingRingOpacity = 0.72
    @State private var trailingRingScale: CGFloat = 0.025
    @State private var trailingRingOpacity = 0.44
    @State private var waveletProgress: CGFloat = 0

    private var primaryColor: Color {
        burst.toManga
            ? Color(red: 0.64, green: 0.38, blue: 0.31)
            : Color(red: 0.24, green: 0.46, blue: 0.53)
    }
    private var secondaryColor: Color {
        burst.toManga
            ? Color(red: 0.43, green: 0.32, blue: 0.52)
            : Color(red: 0.20, green: 0.34, blue: 0.46)
    }
    private var shadowColor: Color {
        burst.toManga
            ? Color(red: 0.15, green: 0.09, blue: 0.14)
            : Color(red: 0.06, green: 0.13, blue: 0.18)
    }

    var body: some View {
        GeometryReader { proxy in
            let origin = resolvedOrigin(in: proxy)
            let diameter = coverageDiameter(from: origin, in: proxy.size)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                primaryColor.opacity(0.76),
                                secondaryColor.opacity(0.66),
                                shadowColor.opacity(0.56)
                            ],
                            center: .center, startRadius: 0, endRadius: diameter * 0.5
                        )
                    )
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(waveScale)
                    .opacity(waveOpacity)
                    .position(origin)

                waveRing(scale: waveScale, opacity: leadingRingOpacity, diameter: diameter, lineWidth: 14)
                    .position(origin)

                waveRing(scale: trailingRingScale, opacity: trailingRingOpacity, diameter: diameter, lineWidth: 5)
                    .position(origin)

                ForEach(0..<10, id: \.self) { index in
                    AppModeSwitchWavelet(
                        index: index, progress: waveletProgress, coverage: diameter * 0.5,
                        primaryColor: primaryColor, secondaryColor: secondaryColor
                    )
                    .position(origin)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .onAppear(perform: animate)
    }

    private func waveRing(scale: CGFloat, opacity: Double, diameter: CGFloat, lineWidth: CGFloat) -> some View {
        Circle()
            .stroke(
                LinearGradient(
                    colors: [primaryColor.opacity(0.82), secondaryColor.opacity(0.6), shadowColor.opacity(0.2)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ),
                lineWidth: lineWidth
            )
            .frame(width: diameter, height: diameter)
            .scaleEffect(scale)
            .opacity(opacity)
    }

    private func resolvedOrigin(in proxy: GeometryProxy) -> CGPoint {
        let fallback = CGPoint(x: 40, y: 60)
        let rootFrame = proxy.frame(in: .named(AppModeManager.transitionCoordinateSpace))
        guard let origin = burst.origin,
              origin.x >= rootFrame.minX, origin.x <= rootFrame.maxX,
              origin.y >= rootFrame.minY, origin.y <= rootFrame.maxY else {
            return fallback
        }
        return CGPoint(x: origin.x - rootFrame.minX, y: origin.y - rootFrame.minY)
    }

    private func coverageDiameter(from origin: CGPoint, in size: CGSize) -> CGFloat {
        (waveCoverageRadius(from: origin, in: size)) * 2
    }

    private func animate() {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.24)) {
                waveScale = 1
                waveOpacity = 0.2
            }
            withAnimation(.easeIn(duration: 0.32).delay(0.24)) {
                waveOpacity = 0
            }
            return
        }

        withAnimation(AppModeManager.switchAnimation) {
            waveScale = 1
            trailingRingScale = 0.96
            waveletProgress = 1
        }
        withAnimation(.easeOut(duration: 0.4).delay(0.35)) {
            leadingRingOpacity = 0
            trailingRingOpacity = 0
        }
        withAnimation(.easeIn(duration: 0.24).delay(0.62)) {
            waveOpacity = 0
        }
    }
}

private struct AppModeSwitchWavelet: View {
    let index: Int
    let progress: CGFloat
    let coverage: CGFloat
    let primaryColor: Color
    let secondaryColor: Color

    private var angle: Double { Double(index) * 36 - 90 }

    var body: some View {
        let radians = angle * .pi / 180
        let distance = 16 + progress * coverage * (0.2 + CGFloat(index % 3) * 0.09)
        let x = CGFloat(cos(radians)) * distance
        let y = CGFloat(sin(radians)) * distance

        Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        (index.isMultiple(of: 2) ? primaryColor : secondaryColor).opacity(0.7),
                        secondaryColor.opacity(0.38),
                        Color.clear
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            )
            .frame(width: 26 + progress * 92, height: 7)
            .rotationEffect(.degrees(angle))
            .offset(x: x, y: y)
            .scaleEffect(1 - progress * 0.3)
            .opacity(Double(max(0, 0.62 - progress * progress * 0.62)))
    }
}
