//
//  MangaWebViewFetch.swift
//  Hoshi
//
//  For a module whose site's Cloudflare protection keeps rejecting
//  fetch/fetchv2 even with a matching cookie/User-Agent (see
//  CloudflareUserAgentStore) — confirmed live (readcomicsonline.ru) that a
//  genuine top-level WKWebView navigation to its /search endpoint returns
//  valid data with no challenge at all, while a fetch()/XHR call to that
//  exact same URL from an already-loaded page of the same site keeps
//  getting Cloudflare's "Just a moment..." page back, even sharing
//  identical cookies. So this doesn't run `fetch()` inside a page — it
//  navigates a hidden WKWebView directly to each requested URL (exactly
//  what CloudflareSolverView's visible one does) and reads back whatever
//  the browser actually rendered. Uses WKWebsiteDataStore.default(), the
//  same store CloudflareSolverView's visible WebView uses, so a clearance
//  cookie the user already solved for is picked up automatically.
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
    private var busyHosts: Set<String> = []
    private var queuedWork: [String: [() -> Void]] = [:]
    /// Keeps each in-flight request's delegate alive for as long as its
    /// navigation is running — WKWebView.navigationDelegate is weak.
    private var activeDelegates: [String: NavigationFetchDelegate] = [:]

    private override init() { super.init() }

    /// Navigates a per-host hidden WKWebView directly to `urlString` (a
    /// real top-level page load) and returns what the browser rendered —
    /// raw JSON text for a JSON response, full HTML markup otherwise.
    /// Requests to the same host are serialized (one shared WKWebView per
    /// host, reused rather than recreated) since two concurrent navigations
    /// on the same WKWebView instance would just cancel each other.
    func fetch(urlString: String, headers: [String: String], method: String, body: String?, completion: @escaping (Int, String?, String?) -> Void) {
        guard let url = URL(string: urlString), let host = url.host else {
            completion(0, nil, "URL non valido")
            return
        }

        let work: () -> Void = { [weak self] in
            guard let self else { return }
            self.performFetch(url: url, host: host, headers: headers, method: method, body: body, completion: completion)
        }

        if busyHosts.contains(host) {
            queuedWork[host, default: []].append(work)
        } else {
            busyHosts.insert(host)
            work()
        }
    }

    private func performFetch(url: URL, host: String, headers: [String: String], method: String, body: String?, completion: @escaping (Int, String?, String?) -> Void) {
        let webView = webViewsByHost[host] ?? WKWebView(frame: .zero)
        webViewsByHost[host] = webView

        var request = URLRequest(url: url)
        request.httpMethod = method
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = body.data(using: .utf8)
        }

        var didComplete = false
        let finishAndAdvance: (Int, String?, String?) -> Void = { [weak self] status, bodyText, errorText in
            guard !didComplete else { return }
            didComplete = true
            self?.activeDelegates.removeValue(forKey: host)
            completion(status, bodyText, errorText)
            self?.advance(host: host)
        }

        let timeout = DispatchWorkItem { finishAndAdvance(0, nil, "Timeout in attesa della risposta") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)

        let delegate = NavigationFetchDelegate(
            onResponse: { [weak webView] status in
                timeout.cancel()
                guard let webView else {
                    finishAndAdvance(status ?? 0, nil, "WebView non disponibile")
                    return
                }
                webView.evaluateJavaScript(Self.extractionScript) { result, error in
                    if let error {
                        finishAndAdvance(status ?? 0, nil, error.localizedDescription)
                        return
                    }
                    finishAndAdvance(status ?? 0, result as? String, nil)
                }
            },
            onFail: { message in
                timeout.cancel()
                finishAndAdvance(0, nil, message)
            }
        )
        activeDelegates[host] = delegate
        webView.navigationDelegate = delegate
        webView.load(request)
    }

    private func advance(host: String) {
        guard var queue = queuedWork[host], !queue.isEmpty else {
            busyHosts.remove(host)
            queuedWork.removeValue(forKey: host)
            return
        }
        let next = queue.removeFirst()
        queuedWork[host] = queue
        next()
    }

    /// A JSON endpoint navigated to directly renders as raw text (what the
    /// user's own screenshot showed for /search) — innerText gets that back
    /// verbatim. Anything else is a real HTML document, where the module's
    /// regex-based scraping needs the actual markup, not its rendered text.
    private static let extractionScript = """
        (function() {
            if (document.contentType && document.contentType.indexOf("json") !== -1) {
                return document.body ? (document.body.innerText || document.body.textContent || "") : "";
            }
            return document.documentElement ? document.documentElement.outerHTML : "";
        })();
        """
}

private final class NavigationFetchDelegate: NSObject, WKNavigationDelegate {
    private let onResponse: (Int?) -> Void
    private let onFail: (String) -> Void
    private var statusCode: Int?
    private var didHandle = false

    init(onResponse: @escaping (Int?) -> Void, onFail: @escaping (String) -> Void) {
        self.onResponse = onResponse
        self.onFail = onFail
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let httpResponse = navigationResponse.response as? HTTPURLResponse {
            statusCode = httpResponse.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !didHandle else { return }
        didHandle = true
        onResponse(statusCode)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !didHandle else { return }
        didHandle = true
        onFail(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !didHandle else { return }
        didHandle = true
        onFail(error.localizedDescription)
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
