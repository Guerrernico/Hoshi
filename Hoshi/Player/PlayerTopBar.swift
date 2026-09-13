//
//  PlayerTopBar.swift
//  Hoshi
//
//  Ported from Shirox's Views/Player/PlayerTopBar.swift, minus the
//  GoogleCast `CastButton` in the right-hand button group (Hoshi has no
//  Chromecast support) and the macCatalyst guard around it (no longer
//  needed once that button is gone).
//

import SwiftUI

struct PlayerTopBar: View {
    let title: String
    var onDismiss: () -> Void
    @Binding var isLocked: Bool
    var onPiP: (() -> Void)? = nil
    var topPadding: CGFloat = 24
    var isLandscape: Bool = true
    var showDismiss: Bool = true
    @AppStorage("playerLiquidGlass") private var playerLiquidGlass = true

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        ZStack(alignment: .top) {
            Text(title)
                .font(isPad ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, isPad ? 84 : 64)
                .frame(height: isPad ? 56 : 44)

            HStack(alignment: .top) {
                if showDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: isPad ? 24 : 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: isPad ? 56 : 44, height: isPad ? 56 : 44)
                            .glassChrome(Circle(), enabled: playerLiquidGlass, off: Color.white.opacity(0.25))
                            .shadow(color: .black.opacity(0.3), radius: 6)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: isPad ? 56 : 44, height: isPad ? 56 : 44)
                }

                Spacer()

                Group {
                    if isLandscape {
                        HStack(spacing: isPad ? 14 : 8) { rightButtons }
                            .padding(.horizontal, isPad ? 12 : 8)
                            .padding(.vertical, isPad ? 6 : 4)
                    } else {
                        VStack(spacing: isPad ? 14 : 8) { rightButtons }
                            .padding(.horizontal, isPad ? 6 : 4)
                            .padding(.vertical, isPad ? 12 : 8)
                    }
                }
                .glassChrome(Capsule(), enabled: playerLiquidGlass, off: Color.white.opacity(0.2))
            }
        }
        .padding(.horizontal, isPad ? 30 : 20)
        .padding(.top, isPad ? topPadding + 10 : topPadding)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var rightButtons: some View {
        let iconSize: CGFloat = isPad ? 20 : 15
        let frameSize: CGFloat = isPad ? 44 : 32

        AirPlayButton()
            .frame(width: frameSize, height: frameSize)
        if onPiP != nil {
            Button { onPiP?() } label: {
                Image(systemName: "pip.enter")
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: frameSize, height: frameSize)
            }
            .buttonStyle(.plain)
        }
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isLocked.toggle() }
        } label: {
            Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: frameSize, height: frameSize)
        }
        .buttonStyle(.plain)
    }
}
