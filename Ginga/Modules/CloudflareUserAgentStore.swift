//
//  CloudflareUserAgentStore.swift
//  Hoshi
//
//  A cf_clearance cookie is checked by Cloudflare against the User-Agent
//  the challenge was solved under — present it again with a different UA
//  and Cloudflare treats the request as a different client and re-issues
//  the challenge instead of granting access, rather than actually
//  rejecting the cookie outright. Solving a host's challenge only ever
//  happens by hand, in the module row's shield-button WebView
//  (CloudflareSolverView) — which stores the real WKWebView UA it was
//  solved under here; fetch/fetchv2 in JavaScriptCore+Extensions.swift (and
//  CloudflareRequestPreparer, for Aidoku .aix sources) check it for the
//  request's host and use it in place of the app's usual rotating
//  User-Agent when present — a no-op for every host that's never been
//  through the solver, so this doesn't touch the anime/video module
//  engine's own already-working behavior.
//
//  Persisted to UserDefaults rather than held only in memory: the cookie
//  itself survives an app relaunch (HTTPCookieStorage keeps it on disk
//  until it expires), so a UA that didn't would leave the two mismatched
//  from the very first request after every relaunch — a valid cookie sent
//  with the wrong UA, re-challenged every time despite having been solved.
//  Mihon avoids the same trap by using one fixed UA everywhere; this
//  gets the same effect per solved host.
//

import Foundation

enum CloudflareUserAgentStore {
    private static let defaultsKey = "cloudflareSolvedUserAgents"
    private static let lock = NSLock()
    private static var agentsByHost: [String: String] = {
        UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }()

    static func set(_ userAgent: String, forHost host: String) {
        lock.lock()
        defer { lock.unlock() }
        agentsByHost[host] = userAgent
        UserDefaults.standard.set(agentsByHost, forKey: defaultsKey)
    }

    static func userAgent(forHost host: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let exact = agentsByHost[host] { return exact }
        return agentsByHost.first { host.hasSuffix($0.key) || $0.key.hasSuffix(host) }?.value
    }
}
