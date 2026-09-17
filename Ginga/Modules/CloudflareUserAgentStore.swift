//
//  CloudflareUserAgentStore.swift
//  Hoshi
//
//  A cf_clearance cookie is checked by Cloudflare against the User-Agent
//  the challenge was solved under — present it again with a different UA
//  and Cloudflare treats the request as a different client and re-issues
//  the challenge instead of granting access, rather than actually
//  rejecting the cookie outright. CloudflareSolverView stores the real
//  WKWebView UA it solved a host's challenge under here; fetch/fetchv2 in
//  JavaScriptCore+Extensions.swift check it for the request's host and use
//  it in place of the app's usual rotating User-Agent when present — a
//  no-op for every host that's never been through the solver, so this
//  doesn't touch the anime/video module engine's own already-working
//  behavior.
//

import Foundation

enum CloudflareUserAgentStore {
    private static let lock = NSLock()
    private static var agentsByHost: [String: String] = [:]

    static func set(_ userAgent: String, forHost host: String) {
        lock.lock()
        defer { lock.unlock() }
        agentsByHost[host] = userAgent
    }

    static func userAgent(forHost host: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let exact = agentsByHost[host] { return exact }
        return agentsByHost.first { host.hasSuffix($0.key) || $0.key.hasSuffix(host) }?.value
    }
}
