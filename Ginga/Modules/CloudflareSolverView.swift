//
//  CloudflareSolverView.swift
//  Hoshi
//
//  A real, visible WKWebView (not the headless one JSController-NetworkFetch
//  already has for JS-heavy-but-not-bot-gated sites) so the user can solve a
//  site's Cloudflare "Verifying you are human" challenge themselves — this
//  engine's fetch/fetchv2 run in JavaScriptCore, which has no DOM/rendering
//  at all and can never pass a challenge that's checking for a real browser.
//  A human solving it in an actual WebKit engine is legitimate (it's exactly
//  who that check exists to let through); this just carries the resulting
//  cookies over to the plain HTTP requests modules make afterward.
//
//  Generic — not tied to any one module/site. Works for any `baseUrl` a
//  module's search/chapters/pages calls keep failing against.
//

import SwiftUI
import WebKit

struct CloudflareSolverView: View {
    let url: URL
    let siteName: String
    /// Called once, when the user taps "Fatto" — after the cookies (if any
    /// were set) have already been copied into HTTPCookieStorage.shared, so
    /// a retry started right after this returns will actually see them.
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var solvedWebView: WKWebView?

    var body: some View {
        NavigationStack {
            ZStack {
                CloudflareWebView(url: url, isLoading: $isLoading, webView: $solvedWebView)

                if isLoading {
                    ProgressView().tint(.white)
                }
            }
            .navigationTitle(siteName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annulla") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fatto") {
                        harvestCookies {
                            onDone()
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Completa la verifica \"Verifying you are human\" qui sotto, poi tocca Fatto in alto.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
            }
        }
    }

    /// Copies every cookie WKWebView picked up for `url`'s host (and its
    /// parent domains — Cloudflare's own clearance cookie is usually set on
    /// the registrable domain, e.g. `.readcomicsonline.ru`) into
    /// HTTPCookieStorage.shared, the jar URLSession.custom (and so
    /// fetch/fetchv2) already reads from automatically. Also records the
    /// WKWebView's own real User-Agent for this host in
    /// CloudflareUserAgentStore — the clearance cookie above is only
    /// actually honored by Cloudflare on later requests that present that
    /// exact same UA; fetchv2's usual rotating fake one would otherwise get
    /// treated as a different, unverified client and re-challenged despite
    /// carrying a valid cookie. No changes needed on the JS/module side
    /// either way.
    private func harvestCookies(completion: @escaping () -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            guard let host = url.host else {
                DispatchQueue.main.async { completion() }
                return
            }
            // Any clearance cookie stored earlier goes first, so the new one
            // isn't sent alongside a stale one (same as the automatic solver).
            CloudflareChallenge.clearStoredClearance(forHost: host)
            for cookie in cookies where host.hasSuffix(cookie.domain) || cookie.domain.hasSuffix(host) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
            guard let solvedWebView else {
                DispatchQueue.main.async { completion() }
                return
            }
            solvedWebView.evaluateJavaScript("navigator.userAgent") { result, _ in
                if let userAgent = result as? String {
                    CloudflareUserAgentStore.set(userAgent, forHost: host)
                }
                DispatchQueue.main.async { completion() }
            }
        }
    }
}

private struct CloudflareWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    @Binding var webView: WKWebView?

    func makeCoordinator() -> Coordinator { Coordinator(isLoading: $isLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        // Deliberately NOT spoofing a User-Agent here, unlike the JS-engine
        // fetch/fetchv2 paths elsewhere — those run in JavaScriptCore with no
        // real browser networking stack behind them, so claiming a browser's
        // UA is the only way to get past basic UA sniffing. This is a real
        // WKWebView with a genuine WebKit/CFNetwork TLS fingerprint; claiming
        // to be some other browser creates exactly the UA/fingerprint
        // mismatch Cloudflare's bot detection is built to catch, which turns
        // "solve it once" into an endless re-challenge loop even for an
        // actual human. Its own default UA is the correct, consistent one.
        webView.load(URLRequest(url: url))
        DispatchQueue.main.async { self.webView = webView }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        init(isLoading: Binding<Bool>) { _isLoading = isLoading }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
    }
}
