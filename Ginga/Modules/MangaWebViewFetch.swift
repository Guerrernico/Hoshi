//
//  MangaWebViewFetch.swift
//  Hoshi
//
//  For a module whose site's Cloudflare protection keeps rejecting
//  fetch/fetchv2 even with a matching cookie/User-Agent (see
//  CloudflareUserAgentStore) — some sites also weigh network-level signals
//  (TLS/HTTP fingerprint) a plain URLSession request can't replicate, no
//  matter how correct its headers look. Rather than trying to impersonate a
//  browser more convincingly, this makes the request FROM a real, hidden
//  WKWebView's own JS `fetch()` — genuinely indistinguishable from the
//  user's own browsing, because it is. It uses WKWebsiteDataStore.default(),
//  the same store CloudflareSolverView's visible WebView uses, so a
//  clearance cookie the user already solved for is picked up automatically
//  with no manual cookie copying needed.
//
//  Exposed to manga module scripts as `pageFetch(url, headers, method,
//  body)`, wired up by MangaJSController alongside the shared fetch/fetchv2
//  — scoped to the manga/comics JSContext only, not the anime one.
//

import Foundation
import JavaScriptCore
import WebKit

/// Every method here touches WKWebView, so every call must already be on
/// the main thread — not marked `@MainActor` (that would fight the plain
/// `DispatchQueue.main.async` style the rest of this JS-bridge layer uses,
/// same as JavaScriptCore+Extensions.swift); callers dispatch explicitly
/// instead, same convention as everything else in this file.
final class MangaWebViewFetchManager: NSObject {
    static let shared = MangaWebViewFetchManager()

    private var webViewsByHost: [String: WKWebView] = [:]
    private var readyHosts: Set<String> = []
    private var pendingLoads: [String: [(Bool, String?) -> Void]] = [:]
    private var loadDelegates: [String: HomeLoadDelegate] = [:]

    private override init() { super.init() }

    func fetch(urlString: String, headers: [String: String], method: String, body: String?, completion: @escaping (Int, String?, String?) -> Void) {
        guard let url = URL(string: urlString), let host = url.host, let scheme = url.scheme else {
            completion(0, nil, "URL non valido")
            return
        }

        ensureHomeLoaded(host: host, scheme: scheme) { [weak self] success, failureReason in
            guard let self, success, let webView = self.webViewsByHost[host] else {
                completion(0, nil, failureReason ?? "Impossibile caricare \(host) nella WebView nascosta")
                return
            }

            let script = Self.buildFetchScript(url: urlString, headers: headers, method: method, body: body)
            var didComplete = false
            let timeout = DispatchWorkItem {
                guard !didComplete else { return }
                didComplete = true
                completion(0, nil, "Timeout in attesa della risposta")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)

            webView.evaluateJavaScript(script) { result, error in
                guard !didComplete else { return }
                didComplete = true
                timeout.cancel()

                if let error {
                    completion(0, nil, error.localizedDescription)
                    return
                }
                guard let dict = result as? [String: Any] else {
                    completion(0, nil, "Risposta della WebView in un formato inatteso")
                    return
                }
                let status = dict["status"] as? Int ?? 0
                let bodyText = dict["body"] as? String
                let errorText = dict["error"] as? String
                completion(status, bodyText, errorText)
            }
        }
    }

    /// Loads (once per host) the plain homepage in a persistent hidden
    /// WKWebView so it picks up cookies/passes any challenge exactly like a
    /// real visit would, then reuses that same instance — and its now-
    /// same-origin JS context — for every subsequent `fetch` call rather
    /// than reloading per request. A page load "succeeding" isn't enough on
    /// its own — Cloudflare's own challenge interstitial is itself a
    /// complete, successfully-loading page (titled "Just a moment..."), so
    /// a hidden WKWebView with an expired/never-granted clearance cookie
    /// would silently sit on that page forever with no human around to
    /// click through it. Checking the loaded title tells the two apart
    /// instead of quietly treating the challenge page as "ready".
    private func ensureHomeLoaded(host: String, scheme: String, completion: @escaping (Bool, String?) -> Void) {
        if readyHosts.contains(host) {
            completion(true, nil)
            return
        }

        if pendingLoads[host] != nil {
            pendingLoads[host]?.append(completion)
            return
        }
        pendingLoads[host] = [completion]

        let webView = webViewsByHost[host] ?? WKWebView(frame: .zero)
        webViewsByHost[host] = webView

        let delegate = HomeLoadDelegate { [weak self] success, failureReason in
            guard let self else { return }
            if success { self.readyHosts.insert(host) }
            let waiters = self.pendingLoads.removeValue(forKey: host) ?? []
            self.loadDelegates.removeValue(forKey: host)
            for waiter in waiters { waiter(success, failureReason) }
        }
        loadDelegates[host] = delegate
        webView.navigationDelegate = delegate

        guard let homeURL = URL(string: "\(scheme)://\(host)/") else {
            delegate.finish(success: false, failureReason: "URL della home page non valido")
            return
        }
        webView.load(URLRequest(url: homeURL))
    }

    /// Payload crosses as base64-encoded JSON rather than splicing strings
    /// into the script — sidesteps every JS-string-literal escaping concern
    /// (quotes, backticks, template interpolation) for URLs/bodies with
    /// arbitrary content (e.g. a search query with an apostrophe).
    private static func buildFetchScript(url: String, headers: [String: String], method: String, body: String?) -> String {
        var payload: [String: Any] = ["url": url, "method": method, "headers": headers]
        if let body { payload["body"] = body }
        let json = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let base64 = json.base64EncodedString()

        return """
        (function() {
            var __bytes = Uint8Array.from(atob("\(base64)"), function(c) { return c.charCodeAt(0); });
            var __req = JSON.parse(new TextDecoder("utf-8").decode(__bytes));
            return fetch(__req.url, {
                method: __req.method,
                headers: __req.headers || {},
                body: __req.body != null ? __req.body : undefined,
                credentials: "include"
            }).then(function(r) {
                return r.text().then(function(text) {
                    return { status: r.status, body: text };
                });
            }).catch(function(e) {
                return { status: 0, body: null, error: String(e) };
            });
        })();
        """
    }
}

private final class HomeLoadDelegate: NSObject, WKNavigationDelegate {
    private let completion: (Bool, String?) -> Void
    private var didFinish = false

    init(completion: @escaping (Bool, String?) -> Void) {
        self.completion = completion
    }

    func finish(success: Bool, failureReason: String? = nil) {
        guard !didFinish else { return }
        didFinish = true
        completion(success, failureReason)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("document.title") { [weak self] result, _ in
            let title = (result as? String) ?? ""
            if title.localizedCaseInsensitiveContains("just a moment") {
                self?.finish(success: false, failureReason: "⚠️ DEBUG: la WebView nascosta è ancora sulla pagina di verifica Cloudflare (cookie scaduto o mai ottenuto) — risolvi di nuovo con l'icona scudo e riprova subito dopo")
            } else {
                self?.finish(success: true)
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(success: false, failureReason: "⚠️ DEBUG: caricamento della home page fallito — \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(success: false, failureReason: "⚠️ DEBUG: caricamento della home page fallito — \(error.localizedDescription)")
    }
}

extension JSContext {
    func setupMangaPageFetch() {
        let pageFetchNativeFunction: @convention(block) (String, Any?, String?, String?, JSValue) -> Void = { urlString, headersAny, method, body, callback in
            var headers: [String: String] = [:]
            if let headersDict = headersAny as? [String: Any] {
                for (key, value) in headersDict {
                    if let str = value as? String {
                        headers[key] = str
                    } else if let num = value as? NSNumber {
                        headers[key] = num.stringValue
                    }
                }
            }
            let httpMethod = method ?? "GET"

            DispatchQueue.main.async {
                MangaWebViewFetchManager.shared.fetch(urlString: urlString, headers: headers, method: httpMethod, body: body) { status, bodyText, errorText in
                    var dict: [String: Any] = ["status": status, "body": bodyText ?? ""]
                    if let errorText { dict["error"] = errorText }
                    callback.call(withArguments: [dict])
                }
            }
        }
        self.setObject(pageFetchNativeFunction, forKeyedSubscript: "pageFetchNative" as NSString)

        let pageFetchDefinition = """
            function pageFetch(url, headers, method, body) {
                return new Promise(function(resolve) {
                    pageFetchNative(url, headers || {}, method || "GET", body || null, function(result) {
                        resolve({
                            status: result.status,
                            _data: result.body || "",
                            error: result.error,
                            text: function() { return Promise.resolve(this._data); },
                            json: function() { return Promise.resolve(JSON.parse(this._data)); }
                        });
                    });
                });
            }
            """
        self.evaluateScript(pageFetchDefinition)
    }
}
