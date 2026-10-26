//
//  TrailerPlayerView.swift
//  Hoshi
//
//  TMDB only hands back a YouTube video key for trailers, not a direct
//  video file AVPlayer could stream — so this plays it via YouTube's own
//  embed page in a WKWebView instead, full-screen with a plain close button.
//

import SwiftUI
import WebKit

struct TrailerPlayerView: View {
    let videoKey: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TrailerWebView(videoKey: videoKey)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .padding()
        }
        .forcesLandscapeOrientation()
    }
}

private struct TrailerWebView: UIViewRepresentable {
    let videoKey: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.isScrollEnabled = false
        return webView
    }

    /// Two earlier approaches both failed on real devices:
    /// - `webView.load(URLRequest)` straight to the embed URL gave "Errore
    ///   di configurazione del video player (153)".
    /// - Wrapping the iframe in an HTML string loaded via
    ///   `loadHTMLString(_:baseURL:)` with a fake youtube.com `baseURL`
    ///   fixed that, but broke playback a different way ("Errore 152-4") —
    ///   WKWebView never actually requests that domain, so the embedded
    ///   player's own origin/referrer check still has nothing real to
    ///   verify against.
    ///
    /// YouTube's embed checks the *hosting page's* origin, which only a
    /// genuine HTTPS navigation can supply — so this now loads a tiny
    /// static proxy page (`docs/youtube.html` in this repo, served over
    /// GitHub Pages) that builds the actual youtube-nocookie.com iframe
    /// client-side from its own `?v=` query param. WKWebView's real
    /// Referer/origin headers for that genuine request are what the
    /// previous two approaches couldn't fake.
    func updateUIView(_ webView: WKWebView, context: Context) {
        guard var components = URLComponents(string: "https://guerrernico.github.io/Hoshi/youtube.html") else { return }
        components.queryItems = [URLQueryItem(name: "v", value: videoKey)]
        guard let url = components.url else { return }
        webView.load(URLRequest(url: url))
    }
}
