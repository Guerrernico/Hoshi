//
//  AppModeSwitchTransition.swift
//  Hoshi
//
//  Ported from Eclipse-main's own anime<->manga mode switch (SoraApp.swift —
//  there called Kanzen/"reader mode" vs Eclipse/"media mode"): a particle
//  burst radiating from wherever the switch button was tapped, playing
//  alongside a plain fade/scale pop-in for whichever section is coming in.
//
//  Originally MangaComicsRootView also carried a circular mask "wipe" (grows
//  on insertion, erases on removal, ā la Eclipse's own Kanzen transition) —
//  removed after confirming it froze that section's own content size across
//  device rotation for as long as it stayed mounted. Wrapping real,
//  persistent content in a custom Animatable ViewModifier + .mask() via
//  .transition(.modifier(active:identity:)) seems to be the issue generally
//  (a fix that made the modifier's body render nothing at rest didn't help
//  either — the problem wasn't what it drew), not anything specific to this
//  one effect, so it wasn't rebuilt with a different mask shape. The particle
//  burst below is unaffected — it's a `zIndex(2)` overlay that's never itself
//  the thing being navigated into, and has no interactive content of its own
//  to freeze.
//
//  The origin/container-size geometry is resolved ONCE by RootView, in plain
//  values, and handed down here — not re-derived per animation frame via a
//  `GeometryReader` nested in this overlay. That nesting (a GeometryReader
//  whose named-coordinate-space lookup has to be re-run on every one of the
//  ~50 frames of an 0.82s transition) is what was locking the whole app up
//  on tap, back when this used a mask. Passing already-resolved CGPoint/
//  CGSize values sidesteps that regardless.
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

// MARK: - Static-side modifier

/// The static side of the switch — always fully visible, on both insertion
/// and removal, so only whichever section is coming in animates.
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
    /// Applied to ContentView: no visual transition of its own — it just
    /// stays put while whichever section is coming in animates over it.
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
