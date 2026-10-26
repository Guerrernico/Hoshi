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

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard let url = URL(string: "https://www.youtube.com/embed/\(videoKey)?playsinline=1&autoplay=1") else { return }
        webView.load(URLRequest(url: url))
    }
}
