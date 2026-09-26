//
//  CloudflareChallengeSolver.swift
//  Hoshi
//
//  Cloudflare support for fetch/fetchv2 (JS modules) and for every Aidoku
//  (.aix) source's request handler, modeled on how the Aidoku app's own
//  Source.modify(url:request:) and UserAgentProvider work: one real
//  WKWebView User-Agent used on every request instead of a rotating fake
//  one, and the Cookie header set explicitly from HTTPCookieStorage rather
//  than trusted to URLSession's own matching — so that once a module row's
//  shield button (CloudflareSolverView) solves a host's challenge by hand,
//  every request to that host afterward actually presents the exact
//  UA+cookie pair that earned the clearance, which Cloudflare requires.
//
//  Deliberately does NOT solve a challenge itself. An earlier version did
//  (an invisible WKWebView probing the URL, popping up automatically if the
//  page needed a human) — removed on request: solving happens only through
//  the module's own WebView (the shield button), not an automatic popup
//  fetch/fetchv2 or an Aidoku source could trigger on their own.
//

import Foundation
import WebKit

enum CloudflareChallenge {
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

        // Found live against batcave.biz: its page-image CDN (a different
        // host, img.batcave.biz) 403s a request with no Referer at all, but
        // accepts one whose Referer is anywhere on the site's own
        // registrable domain — a plain hotlink-protection check, unrelated
        // to the UA/cookie pair above. Using the registrable domain (last
        // two labels, same simplistic approach CloudflareChallenge's own
        // domain matching already uses — not a full public-suffix-list
        // parse) rather than the request's own host means an image on a
        // CDN subdomain gets a Referer pointing at the actual site instead
        // of at itself, which is what a real browser loading that image
        // embedded in a site page would send. Only a fallback (never
        // overwrites a Referer a module/source already set on purpose).
        if request.value(forHTTPHeaderField: "Referer") == nil {
            request.setValue("https://\(registrableDomain(for: host))/", forHTTPHeaderField: "Referer")
        }

        return request
    }

    private static func registrableDomain(for host: String) -> String {
        let labels = host.split(separator: ".")
        guard labels.count > 2 else { return host }
        return labels.suffix(2).joined(separator: ".")
    }
}

/// The request handler every Aidoku (.aix) source is loaded with (handed to
/// `Source(url:interpreterConfig:)`) — prepares the request the same way
/// every other Cloudflare-aware request does (UA + explicit cookies, see
/// CloudflareRequestPreparer above) and sends it once. AidokuRunner's own
/// default is a bare URLSession.shared call with neither. No automatic
/// challenge-solving: a challenge response goes back to the source as-is,
/// same as fetch/fetchv2 on the JS side — see this file's own header.
enum CloudflareAwareNetwork {
    static let requestHandler: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
        let prepared = await CloudflareRequestPreparer.prepare(request)
        return try await URLSession.shared.data(for: prepared)
    }
}
