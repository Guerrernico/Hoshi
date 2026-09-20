//
//  CloudflareChallengeSolver.swift
//  Hoshi
//
//  Automatic Cloudflare challenge handling for fetch/fetchv2, modeled on
//  how Mihon/Tachimanga get past it: the source extension itself has no
//  Cloudflare code at all (confirmed by decompiling the readcomicsonline.ru
//  one) — the host app notices a challenge response, loads that exact URL
//  in a real WebView, waits for the clearance cookie, then retries the
//  original request with that cookie and the WebView's own User-Agent.
//  This does the same: when a request comes back as a challenge, an
//  invisible WKWebView loads the URL, the resulting cookies and the
//  WebView's real UA are copied over (HTTPCookieStorage.shared and
//  CloudflareUserAgentStore), and fetch/fetchv2 retry once from
//  URLSession. Module scripts never see any of it — just the retried
//  response.
//
//  Only handles the non-interactive flavor of challenge. One that needs a
//  human (a Turnstile checkbox) can't be passed by an invisible WebView, so
//  it gives up after `timeout` seconds and the original challenge response
//  goes back to the module, same as before — CloudflareSolverView (the
//  shield button on a Moduli row) is still the way to solve those by hand.
//  After a failure the host isn't retried for a minute, so one unsolvable
//  site doesn't stall every request behind a fresh timeout.
//

import Foundation
import UIKit
import WebKit

enum CloudflareChallenge {
    /// True for a Cloudflare challenge page — `cf-mitigated: challenge` is
    /// the definitive marker; failing that, a 403/503 from Cloudflare whose
    /// body is the "Just a moment..." interstitial.
    static func isChallenge(response: HTTPURLResponse?, body: Data?) -> Bool {
        guard let response, response.statusCode == 403 || response.statusCode == 503 else { return false }
        if response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" { return true }
        guard let server = response.value(forHTTPHeaderField: "Server")?.lowercased(),
              server.contains("cloudflare"),
              let body else { return false }
        let head = String(decoding: body.prefix(4096), as: UTF8.self)
        return head.contains("Just a moment") || head.contains("challenge-platform") || head.contains("cf-chl")
    }

    /// Cloudflare sets its cookies on the registrable domain
    /// (".readcomicsonline.ru"), so a plain equality check against the
    /// request's host would miss them.
    static func cookie(_ cookie: HTTPCookie, matches host: String) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return host == domain || host.hasSuffix("." + domain) || domain.hasSuffix("." + host)
    }
}

final class CloudflareChallengeSolver {
    static let shared = CloudflareChallengeSolver()
    private init() {}

    private var waiters: [String: [(Bool) -> Void]] = [:]
    private var sessions: [String: CloudflareSolveSession] = [:]
    private var lastFailure: [String: Date] = [:]
    private let failureCooldown: TimeInterval = 60

    /// Calls `completion` on the main thread with whether the host's
    /// clearance is now in place. Concurrent requests for the same host
    /// share one attempt instead of each opening their own WebView.
    func solve(url: URL, completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            self.startSolve(url: url, completion: completion)
        }
    }

    /// Called when a request retried after a successful-looking solve
    /// still came back as a challenge — treated like a failed solve, so the
    /// requests that follow don't each pay for another attempt.
    func noteStillChallenged(url: URL) {
        guard let host = url.host else { return }
        DispatchQueue.main.async {
            self.lastFailure[host] = Date()
        }
    }

    private func startSolve(url: URL, completion: @escaping (Bool) -> Void) {
        guard let host = url.host else {
            completion(false)
            return
        }
        if waiters[host] != nil {
            waiters[host]?.append(completion)
            return
        }
        if let failedAt = lastFailure[host], Date().timeIntervalSince(failedAt) < failureCooldown {
            completion(false)
            return
        }

        waiters[host] = [completion]
        let session = CloudflareSolveSession(url: url, host: host) { [weak self] success in
            guard let self else { return }
            if success {
                self.lastFailure.removeValue(forKey: host)
            } else {
                self.lastFailure[host] = Date()
            }
            let pending = self.waiters.removeValue(forKey: host) ?? []
            self.sessions.removeValue(forKey: host)
            for waiter in pending { waiter(success) }
        }
        sessions[host] = session
        session.start()
    }
}

extension CloudflareChallengeSolver {
    func solve(url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            solve(url: url) { continuation.resume(returning: $0) }
        }
    }
}

/// The same challenge handling fetch/fetchv2 have, for the requests an Aidoku
/// (.aix) source makes — those go through AidokuRunner's own networking, not
/// the JS bridge, so they need their own way in. AidokuRunner sends
/// requests via URLSession.shared (so a solved clearance cookie in
/// HTTPCookieStorage.shared is already picked up) but with a default
/// User-Agent that doesn't match the one the challenge was solved under —
/// and Cloudflare only honors the cookie for the UA that earned it. Handed
/// to `Source(url:interpreterConfig:)` as its `requestHandler`.
enum CloudflareAwareNetwork {
    static let requestHandler: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await CloudflareAwareNetwork.send(request, afterChallenge: false)
    }

    private static func send(_ original: URLRequest, afterChallenge: Bool) async throws -> (Data, URLResponse) {
        var request = original
        if let host = request.url?.host, let solvedUserAgent = CloudflareUserAgentStore.userAgent(forHost: host) {
            request.setValue(solvedUserAgent, forHTTPHeaderField: "User-Agent")
        }

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let url = request.url,
              CloudflareChallenge.isChallenge(response: response as? HTTPURLResponse, body: data) else {
            return (data, response)
        }
        if afterChallenge {
            CloudflareChallengeSolver.shared.noteStillChallenged(url: url)
            return (data, response)
        }
        guard await CloudflareChallengeSolver.shared.solve(url: url) else {
            return (data, response)
        }
        return try await CloudflareAwareNetwork.send(original, afterChallenge: true)
    }
}

/// One attempt at clearing one host. Everything here runs on the main thread.
private final class CloudflareSolveSession: NSObject, WKNavigationDelegate {
    /// Kept under the modules' own 20s search timeout (see
    /// MangaServiceManager) so a search that needed a solve still has time
    /// left to finish its retried request afterward.
    private static let timeout: TimeInterval = 14
    private static let pollInterval: TimeInterval = 0.7

    private let url: URL
    private let host: String
    private let onFinish: (Bool) -> Void

    private var webView: WKWebView?
    private var pollTimer: Timer?
    private var startedAt = Date()
    private var initialClearance: String?
    private var mainFrameStatus: Int?
    private var isHarvesting = false
    private var isFinished = false

    init(url: URL, host: String, onFinish: @escaping (Bool) -> Void) {
        self.url = url
        self.host = host
        self.onFinish = onFinish
    }

    func start() {
        // Not spoofing a User-Agent: this is a real WebKit stack, and
        // claiming to be a different browser is exactly the mismatch
        // Cloudflare's checks look for. Its own UA is what gets stored and
        // reused for the retried request instead (see harvestAndFinish).
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: WKWebViewConfiguration())
        web.navigationDelegate = self
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        // Attached to the window (just tiny and nearly transparent) rather
        // than left free-floating — a WebView with no window can have its
        // JavaScript and timers throttled, and Cloudflare's challenge is
        // JavaScript that needs to actually run.
        Self.attachToKeyWindow(web)
        webView = web

        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, !self.isFinished else { return }
            self.initialClearance = self.clearanceCookie(in: cookies)?.value
            self.startedAt = Date()
            web.load(URLRequest(url: self.url))

            let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                self?.poll()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
    }

    private func poll() {
        guard !isFinished, let web = webView else { return }
        if Date().timeIntervalSince(startedAt) > Self.timeout {
            finish(false)
            return
        }
        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, !self.isFinished else { return }
            if let clearance = self.clearanceCookie(in: cookies), clearance.value != self.initialClearance {
                self.harvestAndFinish(cookies: cookies)
            }
        }
    }

    private func clearanceCookie(in cookies: [HTTPCookie]) -> HTTPCookie? {
        cookies.first { $0.name == "cf_clearance" && CloudflareChallenge.cookie($0, matches: host) }
    }

    /// Copies every cookie the WebView holds for this host into the jar
    /// URLSession reads from, and records the WebView's real User-Agent for
    /// the host — the pair the retried request has to present together.
    private func harvestAndFinish(cookies provided: [HTTPCookie]?) {
        guard !isFinished, !isHarvesting, let web = webView else { return }
        isHarvesting = true

        let copyAndFinish: ([HTTPCookie]) -> Void = { [weak self] cookies in
            guard let self else { return }
            for cookie in cookies where CloudflareChallenge.cookie(cookie, matches: self.host) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
            web.evaluateJavaScript("navigator.userAgent") { [weak self] result, _ in
                guard let self else { return }
                if let userAgent = result as? String {
                    CloudflareUserAgentStore.set(userAgent, forHost: self.host)
                }
                self.finish(true)
            }
        }

        if let provided {
            copyAndFinish(provided)
        } else {
            web.configuration.websiteDataStore.httpCookieStore.getAllCookies(copyAndFinish)
        }
    }

    private func finish(_ success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        pollTimer?.invalidate()
        pollTimer = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        onFinish(success)
    }

    private static func attachToKeyWindow(_ view: UIView) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        (windows.first { $0.isKeyWindow } ?? windows.first)?.addSubview(view)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            mainFrameStatus = http.statusCode
        }
        decisionHandler(.allow)
    }

    /// A normal page (2xx/3xx) means the challenge is over — either it was
    /// just passed, or the host's existing cookie was fine all along and it
    /// was only our own request's User-Agent that didn't match. Harvesting
    /// covers both: the cookies and the UA that just loaded the page
    /// successfully.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isFinished, let status = mainFrameStatus, (200..<400).contains(status) else { return }
        harvestAndFinish(cookies: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(error)
    }

    /// The challenge page redirects itself once it's passed, which cancels
    /// the navigation in flight — that's part of the normal flow, not a
    /// failure, so cancellations (and WebKit's "frame load interrupted") are
    /// ignored and the timeout stays the only thing that gives up on it.
    private func handleNavigationFailure(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        finish(false)
    }
}
