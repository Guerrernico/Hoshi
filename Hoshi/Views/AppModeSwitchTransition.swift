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
//  The mask geometry (origin + container size) is resolved ONCE by RootView,
//  in plain values, and handed down here — not re-derived per animation frame
//  via a `GeometryReader` nested inside `.mask()`. That nesting (a
//  GeometryReader whose named-coordinate-space lookup has to be re-run on
//  every one of the ~50 frames of an 0.82s transition) is what was locking
//  the whole app up on tap: the mask's own layout pass depends on the very
//  ancestor that's mid-transition, and iOS's geometry solver never converges.
//  Passing already-resolved CGPoint/CGSize values sidesteps that entirely.
//

import SwiftUI

// MARK: - Tap-origin capture

/// Reports the tapped switch button's own frame (read via `.background(GeometryReader)`
/// on the button, in `.global` coordinates) up to RootView.
struct AppModeSwitchOriginPreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// RootView's own frame, in `.global` coordinates — captured once by a
/// GeometryReader that sits outside the transitioning content (so it's cheap
/// and stable), used to turn the switch button's global position into a
/// point relative to RootView for the wave masks below.
struct AppModeRootFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

// MARK: - Wave mask modifiers

private struct AppModeWaveRevealModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let origin: CGPoint
    let containerSize: CGSize
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// `.transition(.modifier(active:identity:))` keeps applying the
    /// `identity` configuration (progress 1) for as long as the view stays
    /// mounted — not just for the instant the insertion animation finishes —
    /// so a `containerSize`-sized mask here isn't a one-shot animation prop,
    /// it sits on MangaComicsRootView permanently. `containerSize` is a
    /// snapshot from whenever the switch button was last tapped; rotating
    /// the device afterward doesn't re-trigger this transition, so the mask
    /// stayed at the old (e.g. portrait) width while the content underneath
    /// actually rotated to landscape — clipping it down to that narrower
    /// width, black bars down both sides, hiding the leading/trailing
    /// toolbar buttons in the process. Skipping the mask once the reveal is
    /// done (progress >= 1) removes anything here that could ever go stale
    /// relative to content's own current size.
    @ViewBuilder
    func body(content: Content) -> some View {
        if progress >= 1 {
            content
        } else {
            let radius = waveCoverageRadius(from: origin, in: containerSize)
            let diameter = max(4, radius * 2 * min(max(progress, 0), 1))

            content.mask(
                Color.clear
                    .frame(width: containerSize.width, height: containerSize.height)
                    .overlay(
                        Circle()
                            .frame(width: diameter, height: diameter)
                            .position(origin)
                    )
                    .ignoresSafeArea()
            )
        }
    }
}

private struct AppModeWaveCutoutModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let origin: CGPoint
    let containerSize: CGSize
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let radius = waveCoverageRadius(from: origin, in: containerSize)
        let diameter = radius * 2 * min(max(progress, 0), 1)

        content.mask(
            ZStack {
                Rectangle()
                Circle()
                    .frame(width: diameter, height: diameter)
                    .position(origin)
                    .blendMode(.destinationOut)
            }
            .frame(width: containerSize.width, height: containerSize.height)
            .compositingGroup()
            .ignoresSafeArea()
        )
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
    /// `origin` and `containerSize` must already be resolved to RootView's
    /// own coordinate space — see the note at the top of this file.
    static func hoshiModeWave(origin: CGPoint, containerSize: CGSize) -> AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: AppModeWaveRevealModifier(progress: 0, origin: origin, containerSize: containerSize),
                identity: AppModeWaveRevealModifier(progress: 1, origin: origin, containerSize: containerSize)
            ),
            removal: .modifier(
                active: AppModeWaveCutoutModifier(progress: 1, origin: origin, containerSize: containerSize),
                identity: AppModeWaveCutoutModifier(progress: 0, origin: origin, containerSize: containerSize)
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
    /// RootView's own frame's size, resolved once (not via a GeometryReader
    /// nested in here) — see the note at the top of this file.
    let containerSize: CGSize
    /// The tap point, already relative to RootView's own frame.
    let origin: CGPoint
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

    private var diameter: CGFloat {
        waveCoverageRadius(from: origin, in: containerSize) * 2
    }

    var body: some View {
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
        .frame(width: containerSize.width, height: containerSize.height)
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
