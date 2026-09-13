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

enum AppSection: String {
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

    private static let sectionDefaultsKey = "hoshiAppSection"

    /// Persisted across launches — closing the app on Manga/Comics and
    /// reopening it should land back there, not reset to Anime/Film every time.
    @Published var section: AppSection = AppModeManager.loadPersistedSection() {
        didSet {
            UserDefaults.standard.set(section.rawValue, forKey: Self.sectionDefaultsKey)
        }
    }
    /// The tapped switch button's own on-screen center, in `.global`
    /// coordinates — passed in directly by `switchTo(_:origin:)` at the exact
    /// moment of the tap (see AppSectionSwitchButton), not accumulated from
    /// continuous background reports. The switch button is duplicated across
    /// every tab of both sections (Scopri/Anime/Film, and their Manga
    /// equivalents), and every one of those tabs can stay mounted at once —
    /// a shared property fed continuously from all of them would race, with
    /// whichever off-screen tab's button happened to report last winning,
    /// producing a wave that starts from the wrong place.
    @Published private(set) var switchOrigin: CGPoint?
    @Published private(set) var activeBurst: AppModeSwitchBurst?

    private init() {}

    private static func loadPersistedSection() -> AppSection {
        guard let raw = UserDefaults.standard.string(forKey: sectionDefaultsKey) else { return .animeAndMovies }
        return AppSection(rawValue: raw) ?? .animeAndMovies
    }

    /// Switches to `target` with the circular-wave animation, radiating from
    /// `origin` — the on-screen center of the button that was actually
    /// tapped. No-ops if already on `target` — matches Eclipse's own guard
    /// against re-triggering mid-switch.
    func switchTo(_ target: AppSection, origin: CGPoint?) {
        guard section != target else { return }
        if let origin, origin.x.isFinite, origin.y.isFinite {
            switchOrigin = origin
        }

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
