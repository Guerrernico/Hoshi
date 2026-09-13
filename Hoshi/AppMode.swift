//
//  AppMode.swift
//  Hoshi
//
//  Hoshi has two completely separate sections — Anime/Film (streaming, via
//  external modules) and Manga/Comics (reading) — switched between via the
//  toolbar button that used to be an inert "Profilo" placeholder. This is
//  the shared piece of state RootView and both buttons (one in each
//  section, pointing at the other) read/write.
//
//  switchOrigin/activeBurst drive the circular-wave switch animation (see
//  AppModeSwitchTransition.swift), ported from Eclipse-main's own
//  anime<->manga mode switch (there called Kanzen/reader mode vs Eclipse/
//  media mode).
//

import CoreGraphics
import Foundation
import SwiftUI

enum AppSection {
    case animeAndMovies
    case mangaAndComics
}

/// One play of the switch animation — a growing/shrinking circle plus a
/// particle burst, both centered on wherever the switch button was tapped
/// (RootView resolves that point from `switchOrigin` at render time, not
/// from a snapshot stored here).
struct AppModeSwitchBurst: Identifiable, Equatable {
    let id = UUID()
    let toManga: Bool
}

@MainActor
final class AppModeManager: ObservableObject {
    static let shared = AppModeManager()

    /// Same easing Eclipse-main uses for its own mode switch — a slight
    /// overshoot-free ease-out that reads as a quick, deliberate wipe.
    static let switchAnimation = Animation.timingCurve(0.2, 0.75, 0.25, 1, duration: 0.82)

    @Published var section: AppSection = .animeAndMovies
    /// The switch button's last-known center, in `.global` coordinates. Global
    /// (not a custom named coordinate space) is what lets this be captured
    /// reliably from inside a `ToolbarItem` — that content is hosted by
    /// UIKit's navigation bar, a separate hierarchy a named space declared on
    /// RootView can't be resolved across.
    @Published private(set) var switchOrigin: CGPoint?
    @Published private(set) var activeBurst: AppModeSwitchBurst?

    private init() {}

    /// Called continuously (on layout, not just on tap) by whichever switch
    /// button is currently visible, so `switchOrigin` is already correct by
    /// the time the button is actually tapped.
    func recordButtonCenter(_ point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite else { return }
        switchOrigin = point
    }

    /// Switches to `target` with the circular-wave animation, radiating from
    /// the last-recorded switch button position. No-ops if already on
    /// `target` — matches Eclipse's own guard against re-triggering mid-switch.
    func switchTo(_ target: AppSection) {
        guard section != target else { return }

        let burst = AppModeSwitchBurst(toManga: target == .mangaAndComics)
        activeBurst = burst
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.96) { [weak self] in
            if self?.activeBurst?.id == burst.id {
                self?.activeBurst = nil
            }
        }

        withAnimation(Self.switchAnimation) {
            section = target
        }
    }
}
