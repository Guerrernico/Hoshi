//
//  HoshiBackground.swift
//  Hoshi
//
//  Purple-leaning animated background, adapted from Eclipse's "Midnight
//  Purple" atmosphere and ambient motion canvas. Trimmed down to a fixed
//  palette/quality since Hoshi has no per-user theme settings yet.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Palette

enum HoshiPalette {
    private static func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    /// Primary accent used for the animated overlay's rings/particles.
    static let accent = c(0.25, 0.12, 0.45)
    static let topWash = c(0.42, 0.22, 0.58)

    /// Brighter accent for interactive UI (buttons, badges) — `accent` reads
    /// well as a soft background glow but is too dark for legible text.
    static let uiAccent = c(0.38, 0.72, 1.0)

    /// Matches AppTheme.configureTabBarAppearance()'s native UITabBar
    /// background exactly, so CustomTabBar's capsule/circle read as the
    /// same bar the app always had, just reshaped.
    static let tabBarBackground = c(0.06, 0.06, 0.06).opacity(0.92)

    static let meshColors: [Color] = [
        c(0.105, 0.070, 0.210), c(0.165, 0.085, 0.235), c(0.085, 0.090, 0.240),
        c(0.195, 0.082, 0.215), c(0.180, 0.110, 0.300), c(0.095, 0.110, 0.285),
        c(0.150, 0.080, 0.215), c(0.130, 0.100, 0.270), c(0.080, 0.100, 0.235),
        c(0.065, 0.052, 0.110), c(0.078, 0.060, 0.130), c(0.055, 0.055, 0.105)
    ]

    static let verticalStops: [Gradient.Stop] = [
        .init(color: c(0.130, 0.085, 0.235), location: 0.0),
        .init(color: c(0.175, 0.105, 0.285), location: 0.40),
        .init(color: c(0.070, 0.058, 0.120), location: 1.0)
    ]

    static let meshPoints: [SIMD2<Float>] = [
        SIMD2(0.0, 0.0), SIMD2(0.5, 0.0), SIMD2(1.0, 0.0),
        SIMD2(0.0, 0.33), SIMD2(0.46, 0.30), SIMD2(1.0, 0.34),
        SIMD2(0.0, 0.66), SIMD2(0.54, 0.70), SIMD2(1.0, 0.66),
        SIMD2(0.0, 1.0), SIMD2(0.5, 1.0), SIMD2(1.0, 1.0)
    ]
}

// MARK: - Frosted surface background

extension View {
    /// LunaNew's own default `applyLiquidGlassBackground` fallback (its
    /// `oldBackground`, used on every iOS version below 26) — a 20% black
    /// fill layered over `.ultraThinMaterial`. Hoshi has no equivalent
    /// native "liquid glass" API to call directly, but this reproduces the
    /// same visual result: lighter and more alive than a flat solid color,
    /// since the material picks up whatever's behind it (the ambient-tinted
    /// backdrop on MediaDetailView, for instance). The caller's own
    /// `.clipShape(RoundedRectangle(cornerRadius:))` still rounds the
    /// corners same as with a plain color background.
    func hoshiFrostedBackground() -> some View {
        background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.2)
            }
        )
    }
}

// MARK: - Base atmosphere layer

private struct HoshiAtmosphereBaseLayer: View {
    var body: some View {
        if #available(iOS 18.0, *) {
            MeshGradient(width: 3, height: 4, points: HoshiPalette.meshPoints, colors: HoshiPalette.meshColors)
        } else {
            GeometryReader { geo in
                ZStack {
                    LinearGradient(stops: HoshiPalette.verticalStops, startPoint: .top, endPoint: .bottom)
                    RadialGradient(
                        colors: [HoshiPalette.topWash.opacity(0.16), .clear],
                        center: UnitPoint(x: 0.5, y: 0.0),
                        startRadius: 0,
                        endRadius: max(geo.size.width, geo.size.height) * 0.95
                    )
                }
            }
        }
    }
}

// MARK: - Combined background

/// Full-screen purple atmosphere with an animated cosmic overlay on top.
/// Drop this behind screen content, e.g. `ZStack { HoshiBackground(); content }`.
struct HoshiBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    var showsAnimatedOverlay: Bool = true

    var body: some View {
        HoshiAtmosphereBaseLayer()
            .overlay {
                if showsAnimatedOverlay {
                    HoshiAmbientMotionBackground(
                        accentColor: HoshiPalette.accent,
                        motionEnabled: !reduceMotion && scenePhase == .active && isVisible
                    )
                }
            }
            .ignoresSafeArea()
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
    }
}

// MARK: - Animated cosmic overlay

private enum HoshiAmbientQuality: Equatable {
    case low, medium, high

    var layerOpacity: Double {
        switch self {
        case .low: return 0.96
        case .medium, .high: return 1.0
        }
    }
}

struct HoshiAmbientMotionBackground: View {
    let accentColor: Color
    let motionEnabled: Bool

    /// Fixed for now; Hoshi has no settings screen yet to expose these.
    private let quality: HoshiAmbientQuality = .low
    private let frameInterval: Double = 1.0 / 20.0

    private let particles: [(x: CGFloat, y: CGFloat, size: CGFloat, drift: CGFloat, opacity: Double)] = [
        (0.25, 0.24, 2.8, 15, 0.34),
        (0.75, 0.25, 3.2, -15, 0.38),
        (0.39, 0.42, 2.4, 12, 0.30),
        (0.63, 0.50, 2.7, -12, 0.30),
        (0.25, 0.70, 3.0, 14, 0.32),
        (0.76, 0.70, 2.8, -14, 0.32),
        (0.47, 0.18, 2.2, 11, 0.28),
        (0.53, 0.84, 3.0, -11, 0.28),
        (0.36, 0.60, 1.9, 10, 0.24),
        (0.66, 0.34, 2.1, -10, 0.24)
    ]

    var body: some View {
        GeometryReader { proxy in
            ambientLayer(size: proxy.size)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ambientLayer(size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: !motionEnabled)) { timeline in
            Canvas(opaque: false, colorMode: .linear) { context, canvasSize in
                var drawingContext = context
                drawAmbientLayer(
                    context: &drawingContext,
                    size: canvasSize,
                    date: motionEnabled ? timeline.date : Date(timeIntervalSinceReferenceDate: 0)
                )
            }
        }
        .blendMode(.screen)
        .opacity(quality.layerOpacity)
        .compositingGroup()
    }

    private func drawAmbientLayer(context: inout GraphicsContext, size: CGSize, date: Date) {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let center = CGPoint(x: width * 0.5, y: height * 0.5)
        let largeRingDiameter = min(max(min(width, height) * 1.05, 340), min(max(width, height) * 0.96, 760))
        let smallRingDiameter = min(max(min(width, height) * 0.78, 260), min(max(width, height) * 0.74, 560))
        let seconds = date.timeIntervalSinceReferenceDate
        let drift = motionEnabled ? wave(seconds: seconds, period: 19.0) : 0.5
        let pulse = motionEnabled ? wave(seconds: seconds, period: 9.6) : 0.5
        let ringRotation = motionEnabled ? -18 + 360 * normalized(seconds: seconds, period: 28.0) : -18
        let counterRingRotation = motionEnabled ? 14 - 360 * normalized(seconds: seconds, period: 36.0) : 14
        let driftX = lerp(-width * 0.018, width * 0.018, drift)
        let driftY = lerp(height * 0.012, -height * 0.012, drift)

        var pulseContext = context
        pulseContext.addFilter(.blur(radius: 2.5))
        drawEllipseStroke(
            context: &pulseContext,
            center: center,
            diameter: largeRingDiameter * lerp(0.94, 1.06, pulse) * 0.78,
            color: accentColor.opacity(lerpDouble(0.09, 0.18, pulse)),
            lineWidth: lerp(5, 9, pulse)
        )

        drawArc(context: &context, center: shifted(center, x: driftX, y: driftY),
                radius: largeRingDiameter * 0.5 * lerp(0.992, 1.018, pulse),
                startDegrees: ringRotation + 18, endDegrees: ringRotation + 128,
                color: accentColor.opacity(0.30), lineWidth: 1.45)
        drawArc(context: &context, center: shifted(center, x: driftX, y: driftY),
                radius: largeRingDiameter * 0.5 * lerp(0.992, 1.018, pulse),
                startDegrees: ringRotation + 128, endDegrees: ringRotation + 228,
                color: accentColor.opacity(0.22), lineWidth: 1.45)
        drawArc(context: &context, center: shifted(center, x: driftX, y: driftY),
                radius: largeRingDiameter * 0.5 * lerp(0.992, 1.018, pulse),
                startDegrees: ringRotation + 228, endDegrees: ringRotation + 292,
                color: Color.white.opacity(0.16), lineWidth: 1.45)

        drawArc(context: &context, center: shifted(center, x: -driftX, y: -driftY),
                radius: smallRingDiameter * 0.5 * lerp(1.02, 0.98, pulse),
                startDegrees: counterRingRotation + 29, endDegrees: counterRingRotation + 259,
                color: accentColor.opacity(0.28), lineWidth: 1.6)
        drawArc(context: &context, center: shifted(center, x: -driftX, y: -driftY),
                radius: smallRingDiameter * 0.5 * lerp(1.02, 0.98, pulse),
                startDegrees: counterRingRotation + 132, endDegrees: counterRingRotation + 224,
                color: accentColor.opacity(0.20), lineWidth: 1.6)
        drawArc(context: &context, center: shifted(center, x: -driftX * 0.6, y: driftY * 0.6),
                radius: largeRingDiameter * 0.45,
                startDegrees: ringRotation + 79, endDegrees: ringRotation + 130,
                color: accentColor.opacity(lerpDouble(0.58, 0.86, pulse)), lineWidth: 2.4)
        drawArc(context: &context, center: shifted(center, x: driftX * 0.8, y: -driftY * 0.8),
                radius: smallRingDiameter * 0.58,
                startDegrees: counterRingRotation + 160, endDegrees: counterRingRotation + 210,
                color: accentColor.opacity(lerpDouble(0.48, 0.74, pulse)), lineWidth: 2.1)

        for angle in [18.0, 146.0, 274.0] {
            let glintCenter = point(center: center, radius: largeRingDiameter * 0.42, degrees: ringRotation + angle)
            let glintSize = lerp(4.0, 5.4, pulse)
            var glowContext = context
            glowContext.addFilter(.blur(radius: 1.5))
            drawCircle(context: &glowContext, center: glintCenter, diameter: glintSize * 2.2,
                       color: accentColor.opacity(lerpDouble(0.18, 0.26, pulse)))
            drawCircle(context: &context, center: glintCenter, diameter: glintSize,
                       color: Color.white.opacity(lerpDouble(0.30, 0.46, pulse)))
        }

        for particle in particles {
            let particleSize = particle.size * lerp(1.0, 1.25, pulse)
            let particleCenter = CGPoint(
                x: width * particle.x + lerp(-particle.drift, particle.drift, drift),
                y: height * particle.y + lerp(12, -12, drift)
            )
            drawCircle(context: &context, center: particleCenter, diameter: particleSize,
                       color: accentColor.opacity(particle.opacity + lerpDouble(0, 0.08, pulse)))
            drawCircle(context: &context, center: particleCenter, diameter: particleSize,
                       color: Color.white.opacity(particle.opacity * lerpDouble(0.38, 0.55, pulse)))
        }

        guard quality != .low else { return }

        drawMediumMotion(context: &context, size: size, center: center, seconds: seconds,
                          largeRingDiameter: largeRingDiameter, smallRingDiameter: smallRingDiameter)

        guard quality == .high else { return }

        drawHighMotion(context: &context, size: size, center: center, seconds: seconds,
                        largeRingDiameter: largeRingDiameter, smallRingDiameter: smallRingDiameter)
    }

    // MARK: Medium / high motion layers

    private struct CelestialPalette {
        let core: Color
        let cool: Color
        let warm: Color
        let bright: Color
    }

    private func drawMediumMotion(
        context: inout GraphicsContext, size: CGSize, center: CGPoint, seconds: TimeInterval,
        largeRingDiameter: CGFloat, smallRingDiameter: CGFloat
    ) {
        let minDim = min(max(size.width, 1), max(size.height, 1))
        let palette = celestialPalette()

        drawVortexFilaments(context: &context, center: center, minRadius: smallRingDiameter * 0.30,
                             maxRadius: largeRingDiameter * 0.61, seconds: seconds, arms: 2, steps: 48,
                             turns: 0.82, rotationPeriod: 13.0, palette: palette, opacity: 0.20, lineWidth: 1.2)
        drawStarfield(context: &context, size: size, seconds: seconds, count: 26, seedOffset: 0, speedScale: 1.0, palette: palette)
        drawOrbitingEmbers(context: &context, center: center, minDim: minDim, seconds: seconds, count: 18,
                            seedOffset: 0, palette: palette, intensity: 0.78)
        drawEnergyWavefronts(context: &context, center: center, minDim: minDim, seconds: seconds, count: 1,
                              period: 4.6, palette: palette, opacity: 0.18)

        let coronaBreath = wave(seconds: seconds, period: 5.8)
        let coronaWander = wave(seconds: seconds, period: 8.4)
        drawCorona(
            context: &context,
            center: shifted(center, x: lerp(-size.width * 0.025, size.width * 0.025, coronaWander),
                             y: lerp(size.height * 0.018, -size.height * 0.018, coronaBreath)),
            radius: largeRingDiameter * lerp(0.62, 0.74, coronaBreath),
            color: palette.core,
            peak: lerpDouble(0.11, 0.19, coronaBreath)
        )
    }

    private func drawHighMotion(
        context: inout GraphicsContext, size: CGSize, center: CGPoint, seconds: TimeInterval,
        largeRingDiameter: CGFloat, smallRingDiameter: CGFloat
    ) {
        let minDim = min(max(size.width, 1), max(size.height, 1))
        let palette = celestialPalette()

        drawVortexFilaments(context: &context, center: center, minRadius: smallRingDiameter * 0.18,
                             maxRadius: largeRingDiameter * 0.78, seconds: -seconds, arms: 3, steps: 68,
                             turns: 1.22, rotationPeriod: 10.5, palette: palette, opacity: 0.18, lineWidth: 1.05)
        drawKineticMesh(context: &context, size: size, seconds: seconds, count: 20, palette: palette)
        drawStarfield(context: &context, size: size, seconds: seconds, count: 44, seedOffset: 100, speedScale: 1.8, palette: palette)
        drawOrbitingEmbers(context: &context, center: center, minDim: minDim, seconds: -seconds * 1.16, count: 30,
                            seedOffset: 100, palette: palette, intensity: 1.0)
        drawEnergyWavefronts(context: &context, center: center, minDim: minDim, seconds: seconds + 1.1, count: 1,
                              period: 3.2, palette: palette, opacity: 0.22)
        drawMeteorBursts(context: &context, size: size, seconds: seconds, palette: palette)
    }

    private func drawVortexFilaments(
        context: inout GraphicsContext, center: CGPoint, minRadius: CGFloat, maxRadius: CGFloat,
        seconds: TimeInterval, arms: Int, steps: Int, turns: Double, rotationPeriod: Double,
        palette: CelestialPalette, opacity: Double, lineWidth: CGFloat
    ) {
        guard arms > 0, steps > 1, maxRadius > minRadius else { return }
        let rotation = 360 * normalized(seconds: seconds, period: rotationPeriod)

        for arm in 0..<arms {
            var path = Path()
            for index in 0...steps {
                let progress = Double(index) / Double(steps)
                let eased = progress * progress * (3 - 2 * progress)
                let wobble = sin(seconds * 1.05 + progress * 7.0 + Double(arm) * 1.7)
                let radius = lerp(minRadius, maxRadius, eased) + CGFloat(wobble) * maxRadius * 0.025
                let degrees = rotation + Double(arm) * (360 / Double(arms)) + progress * 360 * turns + wobble * 7
                let pt = point(center: center, radius: radius, degrees: degrees)
                if index == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }

            let color: Color
            switch arm % 3 {
            case 0: color = palette.cool
            case 1: color = palette.core
            default: color = palette.warm
            }
            context.stroke(path, with: .color(color.opacity(opacity * 0.22)),
                            style: StrokeStyle(lineWidth: lineWidth * 4.2, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(color.opacity(opacity)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawStarfield(
        context: inout GraphicsContext, size: CGSize, seconds: TimeInterval, count: Int,
        seedOffset: Int, speedScale: Double, palette: CelestialPalette
    ) {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        for index in 0..<count {
            let seed = Double(index + seedOffset)
            let baseX = hash(seed * 3.17 + 1.0)
            let baseY = hash(seed * 5.91 + 4.2)
            let depth = hash(seed * 2.31 + 7.0)
            let travel = seconds * (0.006 + 0.012 * depth) * speedScale
            let x = width * CGFloat(unitFraction(baseX + travel * (index.isMultiple(of: 2) ? 1 : -1)))
            let y = height * CGFloat(unitFraction(baseY + travel * 0.18))
                + CGFloat(sin(seconds * (0.35 + depth * 0.4) + seed)) * (3 + 9 * CGFloat(depth))
            let twinkle = wave(seconds: seconds * (1.0 + depth) + seed * 0.7, period: 1.2 + hash(seed + 9.0) * 2.3)
            let position = CGPoint(x: x, y: y)
            let coreDiameter = CGFloat(0.7 + depth * 2.4) * lerp(0.65, 1.5, twinkle)
            let alpha = (0.12 + 0.54 * twinkle) * (0.42 + 0.58 * depth)
            if depth > 0.68 {
                drawSoftGlow(context: &context, center: position, radius: coreDiameter * 3.2,
                             color: index.isMultiple(of: 3) ? palette.cool : palette.warm, coreOpacity: alpha * 0.38)
            }
            drawCircle(context: &context, center: position, diameter: coreDiameter,
                       color: palette.bright.opacity(min(alpha, 0.86)))
        }
    }

    private func drawOrbitingEmbers(
        context: inout GraphicsContext, center: CGPoint, minDim: CGFloat, seconds: TimeInterval,
        count: Int, seedOffset: Int, palette: CelestialPalette, intensity: Double
    ) {
        guard count > 0 else { return }
        for index in 0..<count {
            let seed = Double(index + seedOffset)
            let depth = hash(seed * 4.17 + 0.8)
            let baseRadius = minDim * CGFloat(0.17 + hash(seed * 1.91 + 3.0) * 0.52)
            let direction = index.isMultiple(of: 2) ? 1.0 : -1.0
            let angularSpeed = direction * (10 + 23 * depth)
            let angle = hash(seed * 8.13) * 360 + seconds * angularSpeed
            let radialWobble = sin(seconds * (0.8 + depth * 0.9) + seed) * Double(minDim) * 0.025
            let radius = max(baseRadius + CGFloat(radialWobble), minDim * 0.08)
            let radians = angle * .pi / 180
            let position = CGPoint(
                x: center.x + CGFloat(cos(radians)) * radius,
                y: center.y + CGFloat(sin(radians)) * radius * (0.68 + 0.18 * CGFloat(depth))
            )
            let twinkle = wave(seconds: seconds + seed, period: 1.4 + depth * 2.2)
            let diameter = CGFloat(1.2 + depth * 3.4) * lerp(0.78, 1.28, twinkle)
            let color = index.isMultiple(of: 3) ? palette.warm : palette.cool

            if index.isMultiple(of: 4) {
                drawArc(context: &context, center: center, radius: radius,
                        startDegrees: angle - direction * (9 + depth * 15), endDegrees: angle,
                        color: color.opacity(intensity * (0.08 + depth * 0.10)), lineWidth: max(0.6, diameter * 0.36))
            }
            drawSoftGlow(context: &context, center: position, radius: diameter * 3.0, color: color,
                         coreOpacity: intensity * (0.14 + 0.20 * twinkle))
            drawCircle(context: &context, center: position, diameter: diameter,
                       color: palette.bright.opacity(min(intensity * (0.34 + 0.48 * twinkle), 0.92)))
        }
    }

    private func drawEnergyWavefronts(
        context: inout GraphicsContext, center: CGPoint, minDim: CGFloat, seconds: TimeInterval,
        count: Int, period: Double, palette: CelestialPalette, opacity: Double
    ) {
        guard count > 0, period > 0 else { return }
        let basePhase = normalized(seconds: seconds, period: period)
        for index in 0..<count {
            let progress = unitFraction(basePhase + Double(index) / Double(count))
            let eased = 1 - pow(1 - progress, 2)
            let fade = pow(1 - progress, 1.4)
            let diameter = minDim * CGFloat(0.36 + eased * 1.22)
            let color = index.isMultiple(of: 2) ? palette.cool : palette.warm
            drawEllipseStroke(context: &context, center: center, diameter: diameter,
                               color: color.opacity(opacity * fade), lineWidth: lerp(2.6, 0.55, progress))
        }
    }

    private func drawKineticMesh(
        context: inout GraphicsContext, size: CGSize, seconds: TimeInterval, count: Int, palette: CelestialPalette
    ) {
        guard count > 2 else { return }
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        var nodes: [CGPoint] = []
        nodes.reserveCapacity(count)

        for index in 0..<count {
            let seed = Double(index)
            let depth = hash(seed * 3.73 + 5.0)
            let x = width * CGFloat(unitFraction(hash(seed * 7.1) + seconds * (0.007 + depth * 0.009)))
            let y = height * CGFloat(unitFraction(
                hash(seed * 4.9 + 2.0) + seconds * (index.isMultiple(of: 2) ? 0.0038 : -0.0038)
                    + sin(seconds * 0.32 + seed) * 0.035
            ))
            nodes.append(CGPoint(x: x, y: y))
        }

        let connectionLimit = max(width, height) * 0.42
        var connections = Path()
        for index in nodes.indices {
            let partnerIndex = (index * 7 + 3) % nodes.count
            guard partnerIndex != index else { continue }
            let a = nodes[index]
            let b = nodes[partnerIndex]
            let distance = hypot(b.x - a.x, b.y - a.y)
            guard distance < connectionLimit else { continue }
            connections.move(to: a)
            connections.addLine(to: b)
        }
        context.stroke(connections, with: .color(palette.core.opacity(0.075)),
                        style: StrokeStyle(lineWidth: 0.65, lineCap: .round))

        for (index, node) in nodes.enumerated() {
            let pulse = wave(seconds: seconds + Double(index) * 0.31, period: 1.7 + hash(Double(index)) * 2.0)
            let color = index.isMultiple(of: 2) ? palette.cool : palette.warm
            drawCircle(context: &context, center: node, diameter: lerp(1.2, 3.3, pulse),
                       color: color.opacity(lerpDouble(0.25, 0.68, pulse)))
        }
    }

    private func drawMeteorBursts(context: inout GraphicsContext, size: CGSize, seconds: TimeInterval, palette: CelestialPalette) {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        for index in 0..<3 {
            let period = 6.2 + Double(index) * 0.9
            let cycle = normalized(seconds: seconds + Double(index) * 2.05, period: period)
            let activeSpan = 0.34
            guard cycle < activeSpan else { continue }
            let progress = cycle / activeSpan
            let visibility = sin(progress * .pi)
            guard visibility > 0.02 else { continue }

            let lane = hash(Double(index) * 7.3 + floor(seconds / period))
            let direction: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            let start = CGPoint(x: direction > 0 ? -width * 0.18 : width * 1.18, y: height * CGFloat(0.08 + lane * 0.54))
            let travel = CGVector(dx: direction * width * 1.36, dy: height * CGFloat(0.20 + lane * 0.10))
            let head = CGPoint(x: start.x + travel.dx * CGFloat(progress), y: start.y + travel.dy * CGFloat(progress))
            let magnitude = max(hypot(travel.dx, travel.dy), 1)
            let unit = CGVector(dx: travel.dx / magnitude, dy: travel.dy / magnitude)
            let tail = CGPoint(x: head.x - unit.dx * width * 0.20, y: head.y - unit.dy * width * 0.20)
            let color = index.isMultiple(of: 2) ? palette.cool : palette.warm
            let tailGradient = Gradient(stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color.opacity(0.34 * visibility), location: 0.72),
                .init(color: palette.bright.opacity(0.82 * visibility), location: 1)
            ])
            var streak = Path()
            streak.move(to: tail)
            streak.addLine(to: head)
            context.stroke(streak, with: .linearGradient(tailGradient, startPoint: tail, endPoint: head),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            drawSoftGlow(context: &context, center: head, radius: 8, color: color, coreOpacity: 0.32 * visibility)
            drawCircle(context: &context, center: head, diameter: 2.4, color: palette.bright.opacity(0.78 * visibility))
        }
    }

    // MARK: Drawing primitives

    private func drawSoftGlow(context: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color, coreOpacity: Double) {
        guard radius > 1, coreOpacity > 0.001 else { return }
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let gradient = Gradient(stops: [
            .init(color: color.opacity(coreOpacity), location: 0.0),
            .init(color: color.opacity(coreOpacity * 0.5), location: 0.45),
            .init(color: color.opacity(coreOpacity * 0.16), location: 0.72),
            .init(color: color.opacity(0), location: 1.0)
        ])
        context.fill(Path(ellipseIn: rect), with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
    }

    private func drawCorona(context: inout GraphicsContext, center: CGPoint, radius: CGFloat, color: Color, peak: Double) {
        guard radius > 1, peak > 0.001 else { return }
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let gradient = Gradient(stops: [
            .init(color: color.opacity(peak * 0.35), location: 0.0),
            .init(color: color.opacity(peak), location: 0.32),
            .init(color: color.opacity(peak * 0.55), location: 0.55),
            .init(color: color.opacity(0), location: 1.0)
        ])
        context.fill(Path(ellipseIn: rect), with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius))
    }

    private func celestialPalette() -> CelestialPalette {
        CelestialPalette(
            core: accentColor,
            cool: hueShifted(accentColor, by: -26, saturationScale: 0.9, brightnessScale: 1.14),
            warm: hueShifted(accentColor, by: 28, saturationScale: 0.95, brightnessScale: 1.08),
            bright: blend(accentColor, .white, 0.42)
        )
    }

    private func blend(_ base: Color, _ other: Color, _ t: Double) -> Color {
#if canImport(UIKit)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard UIColor(base).getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
        let f = CGFloat(min(max(t, 0), 1))
        return Color(
            red: Double(r1 + (r2 - r1) * f),
            green: Double(g1 + (g2 - g1) * f),
            blue: Double(b1 + (b2 - b1) * f),
            opacity: Double(a1 + (a2 - a1) * f)
        )
#else
        return t < 0.5 ? base : other
#endif
    }

    private func hueShifted(_ color: Color, by degrees: Double, saturationScale: Double = 1, brightnessScale: Double = 1) -> Color {
#if canImport(UIKit)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        var hue = (h + CGFloat(degrees / 360)).truncatingRemainder(dividingBy: 1)
        if hue < 0 { hue += 1 }
        return Color(
            hue: Double(hue),
            saturation: Double(min(max(s * CGFloat(saturationScale), 0), 1)),
            brightness: Double(min(max(b * CGFloat(brightnessScale), 0), 1)),
            opacity: Double(a)
        )
#else
        return color
#endif
    }

    private func drawEllipseStroke(context: inout GraphicsContext, center: CGPoint, diameter: CGFloat, color: Color, lineWidth: CGFloat) {
        let rect = CGRect(x: center.x - diameter * 0.5, y: center.y - diameter * 0.5, width: diameter, height: diameter)
        context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: lineWidth)
    }

    private func drawArc(context: inout GraphicsContext, center: CGPoint, radius: CGFloat, startDegrees: Double, endDegrees: Double, color: Color, lineWidth: CGFloat) {
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: .degrees(startDegrees), endAngle: .degrees(endDegrees), clockwise: false)
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
    }

    private func drawCircle(context: inout GraphicsContext, center: CGPoint, diameter: CGFloat, color: Color) {
        let rect = CGRect(x: center.x - diameter * 0.5, y: center.y - diameter * 0.5, width: diameter, height: diameter)
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }

    private func shifted(_ point: CGPoint, x: CGFloat, y: CGFloat) -> CGPoint {
        CGPoint(x: point.x + x, y: point.y + y)
    }

    private func point(center: CGPoint, radius: CGFloat, degrees: Double) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: center.x + CGFloat(cos(radians)) * radius, y: center.y + CGFloat(sin(radians)) * radius)
    }

    private func normalized(seconds: TimeInterval, period: Double) -> Double {
        guard period > 0 else { return 0 }
        let value = seconds.truncatingRemainder(dividingBy: period) / period
        return value < 0 ? value + 1 : value
    }

    private func wave(seconds: TimeInterval, period: Double) -> Double {
        guard period > 0 else { return 0.5 }
        return (sin(normalized(seconds: seconds, period: period) * 2 * .pi) + 1) * 0.5
    }

    private func lerp(_ start: CGFloat, _ end: CGFloat, _ progress: Double) -> CGFloat {
        start + (end - start) * CGFloat(progress)
    }

    private func lerpDouble(_ start: Double, _ end: Double, _ progress: Double) -> Double {
        start + (end - start) * progress
    }

    private func hash(_ value: Double) -> Double {
        let x = sin(value * 12.9898) * 43758.5453
        return x - floor(x)
    }

    private func unitFraction(_ value: Double) -> Double {
        let fraction = value.truncatingRemainder(dividingBy: 1)
        return fraction < 0 ? fraction + 1 : fraction
    }
}
