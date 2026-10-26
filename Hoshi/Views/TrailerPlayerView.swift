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

    /// Loading the embed URL directly as the page (`webView.load(URLRequest)`)
    /// is what produced "Errore di configurazione del video player (153)" —
    /// YouTube's embedded player checks the page's origin against the video's
    /// embed permissions, and a bare WKWebView navigation has no real
    /// origin to check against. Wrapping the iframe in a tiny HTML page and
    /// loading it with `baseURL` set to an actual youtube.com origin gives
    /// it one, which is the standard fix for this failure.
    func updateUIView(_ webView: WKWebView, context: Context) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
            <style>
                html, body { margin: 0; padding: 0; background-color: #000; overflow: hidden; }
                iframe { position: absolute; top: 0; left: 0; width: 100%; height: 100%; border: 0; }
            </style>
        </head>
        <body>
            <iframe
                src="https://www.youtube.com/embed/\(videoKey)?playsinline=1&autoplay=1&rel=0&modestbranding=1"
                frameborder="0"
                allow="autoplay; encrypted-media; picture-in-picture"
                allowfullscreen>
            </iframe>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
    }
}
