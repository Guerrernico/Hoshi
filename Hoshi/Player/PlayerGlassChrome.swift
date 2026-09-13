//
//  PlayerGlassChrome.swift
//  Hoshi
//
//  Ported from Shirox's Views/Shared/View+GlassChrome.swift — trimmed to
//  just the two modifiers the player views actually use (glassChrome,
//  softScrollEdges); the nav-title scroll machinery in the original file
//  is unrelated to the player and isn't ported.
//

import SwiftUI

extension View {
    /// Liquid Glass on iOS 26+ when `enabled`; otherwise the caller's classic `off` background.
    /// Below iOS 26 the glass branch is unreachable, so `off` is always used regardless of `enabled`.
    @ViewBuilder
    func glassChrome(
        _ shape: some Shape,
        enabled: Bool,
        tint: Color? = nil,
        off: some ShapeStyle
    ) -> some View {
        if enabled, #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(), in: shape)
                .contentShape(shape)
        } else {
            background(shape.fill(off))
        }
    }
}

extension View {
    /// The soft scroll-edge effect on iOS 26+; a no-op on older systems.
    @ViewBuilder
    func softScrollEdges(_ edges: Edge.Set = .all) -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }
}
