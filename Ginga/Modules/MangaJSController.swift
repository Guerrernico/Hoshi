//
//  MangaJSController.swift
//  Hoshi
//
//  Manga module counterpart to Hoshi/Modules/JSController.swift — its own
//  JSContext/singleton rather than reusing the video one (that one's a
//  shared mutable `context`; running an anime search and a manga search at
//  the same time would race over which module's script is currently
//  loaded). Reuses `setupJavaScriptEnvironment()` directly though — that
//  extension on JSContext (fetch/fetchv2/scraping utilities) is content-
//  agnostic, nothing about it assumes video.
//

import Foundation
import JavaScriptCore

final class MangaJSController: NSObject {
    static let shared = MangaJSController()
    var context: JSContext

    override init() {
        self.context = JSContext()
        super.init()
        context.setupJavaScriptEnvironment()
        context.setupMangaPageFetch()
    }

    func loadScript(_ script: String) {
        context = JSContext()
        context.setupJavaScriptEnvironment()
        context.setupMangaPageFetch()
        context.evaluateScript(script)
        if let exception = context.exception {
            Logger.shared.log("Error loading manga module script: \(exception)", type: "Error")
        }
    }
}
