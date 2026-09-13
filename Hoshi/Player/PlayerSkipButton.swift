//
//  PlayerSkipButton.swift
//  Hoshi
//
//  Ported verbatim from Shirox's Views/Player/PlayerSkipButton.swift.
//

import SwiftUI

struct PlayerSkipButton: View {
    let segmentType: SkipSegmentType
    let onSkip: () -> Void
    @AppStorage("playerLiquidGlass") private var playerLiquidGlass = true

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        Button(action: onSkip) {
            HStack(spacing: isPad ? 8 : 5) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: isPad ? 18 : 15, weight: .medium))
                Text(segmentType.label)
                    .font(isPad ? .body.weight(.semibold) : .subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, isPad ? 20 : 14)
            .frame(height: isPad ? 48 : 36)
            .glassChrome(Capsule(), enabled: playerLiquidGlass, off: Color.white.opacity(0.2))
        }
        .buttonStyle(.plain)
    }
}
