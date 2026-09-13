//
//  PlayerSubtitleOverlay.swift
//  Hoshi
//
//  Ported from Shirox's Views/Player/PlayerSubtitleOverlay.swift, iOS-only
//  (the original also handled tvOS/macOS safe-area lookups).
//

import SwiftUI
import UIKit

struct PlayerSubtitleOverlay: View {
    let cues: [SubtitleCue]
    let currentTime: Double
    let showControls: Bool
    @ObservedObject var settings: SubtitleSettingsManager

    private var activeCue: SubtitleCue? {
        guard !cues.isEmpty else { return nil }
        let adjustedTime = currentTime + settings.delaySeconds
        return cues.first { ($0.start...$0.end).contains(adjustedTime) }
    }

    private var safeAreaBottomInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .windows.first?.safeAreaInsets.bottom ?? 0
    }

    private var controlsRiseOffset: CGFloat {
        let s = safeAreaBottomInset
        return max(16, s + 8) - s + 60   // ≈ 68pt on modern iPhones
    }

    // Black outline for light text, white outline for dark text.
    private var outlineColor: Color {
        let ui = UIColor(settings.foregroundColor)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.5 ? .black : .white
    }

    var body: some View {
        VStack {
            Spacer()

            if settings.enabled, let cue = activeCue {
                Text(cue.text)
                    .font(.system(size: settings.fontSize))
                    .foregroundStyle(settings.foregroundColor)
                    .shadow(color: outlineColor, radius: 0, x: -1, y:  0)
                    .shadow(color: outlineColor, radius: 0, x:  1, y:  0)
                    .shadow(color: outlineColor, radius: 0, x:  0, y: -1)
                    .shadow(color: outlineColor, radius: 0, x:  0, y:  1)
                    .shadow(radius: settings.shadowRadius)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, settings.backgroundEnabled ? 6 : 0)
                    .background(
                        settings.backgroundEnabled
                            ? RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.6))
                            : nil
                    )
                    .padding(.bottom, 15 + max(0, CGFloat(settings.bottomPadding) - controlsRiseOffset))
                    .offset(y: showControls ? -min(CGFloat(settings.bottomPadding), controlsRiseOffset) : 0)
                    .animation(.easeInOut(duration: 0.2), value: showControls)
                    .transition(.identity)
            }
        }
    }
}
