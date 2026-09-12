//
//  JSController.swift
//  Hoshi
//
//  Ported verbatim from LunaNew — runs a module's JavaScript in a fresh
//  JSContext so its searchResults/extractDetails/extractEpisodes/
//  extractStreamUrl functions can be called from Swift.
//

import SwiftUI
import JavaScriptCore

class JSController: NSObject, ObservableObject {
    static let shared = JSController()
    var context: JSContext

    override init() {
        self.context = JSContext()
        super.init()
        setupContext()
    }

    func setupContext() {
        context.setupJavaScriptEnvironment()
    }

    func loadScript(_ script: String) {
        context = JSContext()
        context.setupJavaScriptEnvironment()
        context.evaluateScript(script)
        if let exception = context.exception {
            Logger.shared.log("Error loading script: \(exception)", type: "Error")
        }
    }
}
