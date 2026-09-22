//
//  CloudflareChallengeSolver.swift
//  Hoshi
//
//  Automatic Cloudflare challenge handling, modeled on how the Aidoku app
//  (Core/Sources/Cloudflare/CloudflareHandler.swift, Extensions/
//  AidokuRunner/AidokuRunner.swift and UserAgentProvider.swift) does it —
//  a mechanism that's known to work for readcomicsonline.ru specifically.
//  Mihon/Tachimanga work the same way in outline; neither puts any
//  Cloudflare code in the sources themselves (the readcomicsonline.ru
//  extension has none), it's all the host app's job. What that comes down to:
//
//   1. One User-Agent for everything: the real WKWebView `navigator.userAgent`
//      (WebViewUserAgent), sent on every request, so a challenge solved in a
//      WebView is solved under the very UA the requests then present.
//   2. The Cookie header is set explicitly from HTTPCookieStorage on every
//      request (CloudflareRequestPreparer), rather than trusting URLSession
//      to pick the clearance cookie up on its own.
//   3. When a request comes back as a challenge, that URL is loaded in a
//      WKWebView with that UA; once it earns a new cf_clearance cookie the
//      cookies are copied over and the request retried. If the page needs a
//      human (a Turnstile checkbox), that same WebView is presented in a
//      popup — automatically, nobody has to go find a button — and closes
//      itself once solved.
//
//  Used by fetch/fetchv2 (JS modules) and by the request handler every Aidoku
//  (.aix) source is loaded with. After a failure (or the user closing the
//  popup) the host isn't retried for a minute, so one unsolvable site
//  doesn't stall every request behind a fresh attempt.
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
        return head.contains("Just a moment") || head.contains("challenge-platform")
            || head.contains("cf-chl") || head.contains("challenge-error-title")
    }

    /// Loose match, for picking a solved host's cookies out of a WebView's
    /// store — Cloudflare sets its cookies on the registrable domain
    /// (".readcomicsonline.ru"), so a plain equality check against the
    /// request's host would miss them.
    static func cookie(_ cookie: HTTPCookie, matches host: String) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return host == domain || host.hasSuffix("." + domain) || domain.hasSuffix("." + host)
    }

    /// Strict match, for deciding which stored cookies a request to `host`
    /// carries: the cookie's domain is the host or a parent of it. Domain
    /// only — deliberately not Foundation's own path/secure/partition
    /// matching, which is exactly what can leave a WebView-sourced
    /// clearance cookie out of a request (see CloudflareRequestPreparer).
    static func cookie(_ cookie: HTTPCookie, appliesTo host: String) -> Bool {
        let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let host = host.lowercased()
        return host == domain || host.hasSuffix("." + domain)
    }

    /// Drops any clearance cookie already stored for `host`, so a fresh one
    /// isn't sent alongside a stale one (the same cookie under a slightly
    /// different domain spelling wouldn't overwrite it, and Cloudflare
    /// could read the stale one first).
    static func clearStoredClearance(forHost host: String) {
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] where cookie.name == "cf_clearance" && Self.cookie(cookie, appliesTo: host) {
            storage.deleteCookie(cookie)
        }
    }
}

/// The real WKWebView User-Agent, fetched once — what Aidoku's
/// UserAgentProvider does. Using it for every request (instead of a
/// rotating fake one) is what keeps a challenge solved in a WebView
/// honored by the requests that follow.
enum WebViewUserAgent {
    private static let lock = NSLock()
    private static var cached: String?

    private static func cachedValue() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    private static func store(_ userAgent: String) {
        lock.lock()
        defer { lock.unlock() }
        cached = userAgent
    }

    static func current() async -> String? {
        if let existing = cachedValue() { return existing }
        guard let fetched = await fetch() else { return nil }
        store(fetched)
        return fetched
    }

    @MainActor
    private static func fetch() async -> String? {
        let webView = WKWebView(frame: .zero)
        guard let result = try? await webView.evaluateJavaScript("navigator.userAgent") else { return nil }
        return result as? String
    }
}

/// Aidoku's `Source.modify(url:request:)`: before a request goes out, adds
/// the WebView User-Agent (when the source didn't set its own) and puts the
/// stored cookies for its host straight into the Cookie header — Aidoku
/// notes this is "for cloudflare". Relying on URLSession to attach a
/// clearance cookie copied over from a WebView is the shakier route; setting
/// it by hand always sends it.
enum CloudflareRequestPreparer {
    static func prepare(_ original: URLRequest) async -> URLRequest {
        var request = original
        guard let host = request.url?.host else { return request }

        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            // A host that's been through a solve keeps the exact UA it was
            // solved under; anything else gets the shared WebView one.
            let userAgent: String?
            if let solved = CloudflareUserAgentStore.userAgent(forHost: host) {
                userAgent = solved
            } else {
                userAgent = await WebViewUserAgent.current()
            }
            if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        }

        let now = Date()
        let cookies = (HTTPCookieStorage.shared.cookies ?? []).filter {
            CloudflareChallenge.cookie($0, appliesTo: host) && ($0.expiresDate.map { $0 > now } ?? true)
        }
        if !cookies.isEmpty, var cookieHeader = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] {
            if let existing = request.value(forHTTPHeaderField: "Cookie"), !existing.isEmpty {
                cookieHeader += "; " + existing
            }
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }
        return request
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
    /// `userAgent` is the UA the WebView solves under — pass the requests'
    /// own so the two match by construction; nil leaves WebKit's default.
    func solve(url: URL, userAgent: String? = nil, completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            self.startSolve(url: url, userAgent: userAgent, completion: completion)
        }
    }

    func solve(url: URL, userAgent: String? = nil) async -> Bool {
        await withCheckedContinuation { continuation in
            solve(url: url, userAgent: userAgent) { continuation.resume(returning: $0) }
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

    private func startSolve(url: URL, userAgent: String?, completion: @escaping (Bool) -> Void) {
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
        let session = CloudflareSolveSession(url: url, host: host, userAgent: userAgent) { [weak self] success in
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

/// The request handler every Aidoku (.aix) source is loaded with (handed to
/// `Source(url:interpreterConfig:)`), doing what Aidoku's own does: prepare
/// the request (UA + explicit cookies), and on a Cloudflare challenge
/// response solve it and retry once. AidokuRunner's default is a bare
/// URLSession.shared call with neither.
enum CloudflareAwareNetwork {
    static let requestHandler: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await CloudflareAwareNetwork.send(request, afterChallenge: false)
    }

    private static func send(_ original: URLRequest, afterChallenge: Bool) async throws -> (Data, URLResponse) {
        let request = await CloudflareRequestPreparer.prepare(original)
        let (data, response) = try await URLSession.shared.data(for: request)

        guard let url = request.url,
              CloudflareChallenge.isChallenge(response: response as? HTTPURLResponse, body: data) else {
            return (data, response)
        }
        if afterChallenge {
            CloudflareChallengeSolver.shared.noteStillChallenged(url: url)
            return (data, response)
        }
        let solved = await CloudflareChallengeSolver.shared.solve(
            url: url,
            userAgent: request.value(forHTTPHeaderField: "User-Agent")
        )
        guard solved else { return (data, response) }
        // Prepared again from `original`, so the retry picks up the
        // cookies the solve just stored.
        return try await CloudflareAwareNetwork.send(original, afterChallenge: true)
    }
}

/// One attempt at clearing one host. Everything here runs on the main thread.
private final class CloudflareSolveSession: NSObject, WKNavigationDelegate, UIAdaptivePresentationControllerDelegate {
    /// How long the invisible WebView gets before the popup is shown
    /// unconditionally (see poll()) — a non-interactive challenge usually
    /// clears within ~5s on its own, so this avoids flashing the popup for
    /// it, without leaving a real (interactive) one to just quietly fail:
    /// **not** gated on the JS challenge-page sniff below actually
    /// recognizing the page. The reported symptom (automatic solving
    /// silently doing nothing, while the shield button's own visible
    /// solver — a plain WKWebView with no sniffing at all — did pass the
    /// same challenge) points at exactly this: the sniff's exact-match
    /// checks (a Turnstile input, specific Cloudflare error element ids,
    /// the literal title "Just a moment...") can go the whole run without
    /// matching if the real markup differs even slightly, in which case
    /// the popup never showed and the attempt just timed out. This is the
    /// fix: once this deadline passes, show the popup regardless of what
    /// the sniff thinks is on screen — worst case an already-clearing
    /// challenge gets a popup that dismisses itself a moment later, which
    /// is a much safer failure mode than never showing it at all. Not
    /// verified against the live site (no device), so treat this as the
    /// best fix available from reading the code, not a confirmed root
    /// cause — re-check if it still doesn't show up.
    private static let hiddenTimeout: TimeInterval = 6
    private static let pollInterval: TimeInterval = 0.7

    private let url: URL
    private let host: String
    private let userAgent: String?
    private let onFinish: (Bool) -> Void

    private var webView: WKWebView?
    private var popup: UINavigationController?
    private var pollTimer: Timer?
    private var startedAt = Date()
    private var initialClearance: String?
    private var mainFrameStatus: Int?
    private var hasShownPopup = false
    private var isChecking = false
    private var isHarvesting = false
    private var isFinished = false

    init(url: URL, host: String, userAgent: String?, onFinish: @escaping (Bool) -> Void) {
        self.url = url
        self.host = host
        self.userAgent = userAgent
        self.onFinish = onFinish
    }

    func start() {
        let config = WKWebViewConfiguration()
        // Match the rendering mode to the UA, as Aidoku does — a mobile UA
        // served the desktop layout is one more thing that looks off.
        if let userAgent, userAgent.contains("iPhone") || userAgent.contains("iPad") {
            config.defaultWebpagePreferences.preferredContentMode = .mobile
        }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        web.customUserAgent = userAgent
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

    // MARK: - Progress

    private func poll() {
        guard !isFinished, !isChecking, let web = webView else { return }

        // The one unconditional guarantee: past this deadline the popup
        // shows no matter what the sniff below thinks is on screen — see
        // hiddenTimeout's own comment for why that matters.
        if !hasShownPopup && Date().timeIntervalSince(startedAt) > Self.hiddenTimeout {
            showPopup()
            return
        }

        isChecking = true
        web.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, !self.isFinished else { return }
            let hasNewClearance = self.clearanceCookie(in: cookies).map { $0.value != self.initialClearance } ?? false
            // Sniffed on every tick (not just after hiddenTimeout) so a
            // challenge that's recognized gets the popup sooner than the
            // fixed deadline — purely an early-exit optimization for the
            // cases the sniff does catch; it changes nothing about whether
            // the popup eventually shows.
            self.checkForChallengePage { isChallengePage in
                self.isChecking = false
                guard !self.isFinished else { return }
                if hasNewClearance && !isChallengePage {
                    self.harvestAndFinish(cookies: cookies)
                } else if isChallengePage && !self.hasShownPopup {
                    self.showPopup()
                }
            }
        }
    }

    private func clearanceCookie(in cookies: [HTTPCookie]) -> HTTPCookie? {
        cookies.first { $0.name == "cf_clearance" && CloudflareChallenge.cookie($0, matches: host) }
    }

    /// Same check Aidoku runs (a Turnstile input, Cloudflare's own error
    /// elements, or the "Just a moment..." title), loosened from an exact
    /// title match to a substring one — this is only ever used to show the
    /// popup *earlier* than hiddenTimeout's own unconditional fallback (see
    /// its comment), never to decide whether to show it at all, so a false
    /// positive here just means the popup appears a little sooner than it
    /// otherwise would have, not a wrong result.
    private func checkForChallengePage(_ completion: @escaping (Bool) -> Void) {
        guard let web = webView else {
            completion(false)
            return
        }
        let js = """
        (function() {
            if (document.querySelector('input[name="cf-turnstile-response"]') !== null) return true;
            if (document.getElementById('challenge-error-title') !== null) return true;
            if (document.getElementById('challenge-error-text') !== null) return true;
            return (document.title || '').indexOf('Just a moment') !== -1;
        })();
        """
        web.evaluateJavaScript(js) { result, _ in
            completion((result as? NSNumber)?.boolValue ?? false)
        }
    }

    /// Replaces any stale clearance cookie with the WebView's cookies for
    /// this host, and records the WebView's real User-Agent — the pair the
    /// retried request has to present together.
    private func harvestAndFinish(cookies provided: [HTTPCookie]?) {
        guard !isFinished, !isHarvesting, let web = webView else { return }
        isHarvesting = true

        let copyAndFinish: ([HTTPCookie]) -> Void = { [weak self] cookies in
            guard let self else { return }
            CloudflareChallenge.clearStoredClearance(forHost: self.host)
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
        popup?.dismiss(animated: true)
        popup = nil
        onFinish(success)
    }

    // MARK: - Popup

    /// Moves the very same WebView (already mid-challenge) into a visible
    /// sheet for the user to solve, like Aidoku's WebViewViewController.
    private func showPopup() {
        guard !isFinished, !hasShownPopup, let web = webView, let presenter = Self.topViewController() else { return }
        hasShownPopup = true

        let controller = CloudflarePopupViewController(webView: web, siteName: host) { [weak self] in
            self?.finish(false)
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.presentationController?.delegate = self
        popup = navigation
        presenter.present(navigation, animated: true)
    }

    /// Swiping the sheet down counts as closing it.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        popup = nil
        finish(false)
    }

    private static func keyWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        return windows.first { $0.isKeyWindow } ?? windows.first
    }

    private static func attachToKeyWindow(_ view: UIView) {
        keyWindow()?.addSubview(view)
    }

    private static func topViewController() -> UIViewController? {
        var top = keyWindow()?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            mainFrameStatus = http.statusCode
        }
        decisionHandler(.allow)
    }

    /// A normal page (2xx/3xx) that isn't a challenge means it's over —
    /// either it was just passed, or the host's existing cookie was fine all
    /// along and only our own request's User-Agent didn't match. Harvesting
    /// covers both: the cookies and the UA that just loaded the page.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isFinished, let status = mainFrameStatus, (200..<400).contains(status) else { return }
        checkForChallengePage { [weak self] isChallengePage in
            guard let self, !self.isFinished, !isChallengePage else { return }
            self.harvestAndFinish(cookies: nil)
        }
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

/// The sheet the challenge WebView is shown in when it needs a person.
private final class CloudflarePopupViewController: UIViewController {
    private let webView: WKWebView
    private let siteName: String
    private let onClose: () -> Void

    init(webView: WKWebView, siteName: String, onClose: @escaping () -> Void) {
        self.webView = webView
        self.siteName = siteName
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = siteName
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Chiudi",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )

        webView.removeFromSuperview()
        webView.alpha = 1
        webView.isUserInteractionEnabled = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    @objc private func closeTapped() {
        onClose()
    }
}
