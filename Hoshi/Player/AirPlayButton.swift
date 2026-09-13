//
//  AirPlayButton.swift
//  Hoshi
//
//  Ported from Shirox's Views/Player/AirPlayButton.swift, without the
//  GoogleCast `CastButton` it also declared — Hoshi has no Chromecast
//  support (see the scoping decision when this player was ported).
//

import SwiftUI
import AVKit

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        // Rank video-capable receivers (Apple TV, AirPlay 2 TVs) above speakers. Without
        // it the picker leads with HomePods for what is a video player, and choosing one
        // hands over audio only — the phone keeps the picture and the user sees a bug.
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
