//
//  SubtitleSettingsManager.swift
//  Hoshi
//
//  Ported from Shirox's Services/SubtitleSettingsManager.swift, iOS-only
//  (Hoshi has no macOS/tvOS target, so the NSColor branch is dropped).
//

import SwiftUI
import Combine

@MainActor
final class SubtitleSettingsManager: ObservableObject {
    static let shared = SubtitleSettingsManager()

    private enum Keys {
        static let enabled           = "subtitle.enabled"
        static let fontSize          = "subtitle.fontSize"
        static let shadowRadius      = "subtitle.shadowRadius"
        static let backgroundEnabled = "subtitle.backgroundEnabled"
        static let bottomPadding     = "subtitle.bottomPadding"
        static let delay             = "subtitle.delay"
        static let colorR            = "subtitle.color.r"
        static let colorG            = "subtitle.color.g"
        static let colorB            = "subtitle.color.b"
        static let colorA            = "subtitle.color.a"
    }

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled) }
    }

    @Published var foregroundColor: Color {
        didSet { saveColor(foregroundColor) }
    }

    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: Keys.fontSize) }
    }

    @Published var shadowRadius: Double {
        didSet { UserDefaults.standard.set(shadowRadius, forKey: Keys.shadowRadius) }
    }

    @Published var backgroundEnabled: Bool {
        didSet { UserDefaults.standard.set(backgroundEnabled, forKey: Keys.backgroundEnabled) }
    }

    @Published var bottomPadding: Double {
        didSet { UserDefaults.standard.set(bottomPadding, forKey: Keys.bottomPadding) }
    }

    @Published var delaySeconds: Double {
        didSet { UserDefaults.standard.set(delaySeconds, forKey: Keys.delay) }
    }

    private init() {
        UserDefaults.standard.register(defaults: [
            Keys.enabled:           true,
            Keys.fontSize:          24.0,
            Keys.shadowRadius:      2.0,
            Keys.backgroundEnabled: false,
            Keys.bottomPadding:     60.0,
            Keys.delay:             0.0
        ])

        let d = UserDefaults.standard
        enabled           = d.bool(forKey: Keys.enabled)
        fontSize          = d.double(forKey: Keys.fontSize)
        shadowRadius      = d.double(forKey: Keys.shadowRadius)
        backgroundEnabled = d.bool(forKey: Keys.backgroundEnabled)
        bottomPadding     = d.double(forKey: Keys.bottomPadding)
        delaySeconds      = d.double(forKey: Keys.delay)
        foregroundColor   = SubtitleSettingsManager.loadColorFromDefaults()
    }

    private func saveColor(_ color: Color) {
        let native = UIColor(color)
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        native.getRed(&r, green: &g, blue: &b, alpha: &a)

        let d = UserDefaults.standard
        d.set(Double(r), forKey: Keys.colorR)
        d.set(Double(g), forKey: Keys.colorG)
        d.set(Double(b), forKey: Keys.colorB)
        d.set(Double(a), forKey: Keys.colorA)
    }

    private static func loadColorFromDefaults() -> Color {
        let d = UserDefaults.standard
        guard d.object(forKey: Keys.colorR) != nil else { return .white }
        return Color(
            red:     d.double(forKey: Keys.colorR),
            green:   d.double(forKey: Keys.colorG),
            blue:    d.double(forKey: Keys.colorB),
            opacity: d.double(forKey: Keys.colorA)
        )
    }
}
