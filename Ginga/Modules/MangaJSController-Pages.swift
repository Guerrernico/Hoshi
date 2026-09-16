//
//  MangaJSController-Pages.swift
//  Hoshi
//
//  Calls a manga module's `extractPages(url)` JS function — the manga
//  counterpart to the video modules' extractStreamUrl, just a plain JSON
//  array of page image URLs in reading order instead of a stream shape.
//

import JavaScriptCore

extension MangaJSController {
    func fetchPages(chapterUrl: String, completion: @escaping ([String]) -> Void) {
        if let exception = context.exception {
            Logger.shared.log("JavaScript exception: \(exception)", type: "Error")
            completion([])
            return
        }

        guard let extractPagesFunction = context.objectForKeyedSubscript("extractPages") else {
            Logger.shared.log("No JavaScript function extractPages found", type: "Error")
            completion([])
            return
        }

        guard let promise = extractPagesFunction.call(withArguments: [chapterUrl]) else {
            Logger.shared.log("extractPages did not return a Promise", type: "Error")
            completion([])
            return
        }

        var hasCompleted = false
        let completionQueue = DispatchQueue(label: "manga.pages.completion")

        let timeoutWorkItem = DispatchWorkItem {
            Logger.shared.log("Timeout for extractPages", type: "Warning")
            completionQueue.sync {
                guard !hasCompleted else { return }
                hasCompleted = true
                DispatchQueue.main.async { completion([]) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeoutWorkItem)

        let thenBlock: @convention(block) (JSValue) -> Void = { result in
            timeoutWorkItem.cancel()
            completionQueue.sync {
                guard !hasCompleted else { return }
                hasCompleted = true

                guard let jsonString = result.toString(), let data = jsonString.data(using: .utf8) else {
                    DispatchQueue.main.async { completion([]) }
                    return
                }
                do {
                    guard let array = try JSONSerialization.jsonObject(with: data, options: []) as? [String] else {
                        DispatchQueue.main.async { completion([]) }
                        return
                    }
                    DispatchQueue.main.async { completion(array) }
                } catch {
                    Logger.shared.log("JSON parsing error of extractPages: \(error)", type: "Error")
                    DispatchQueue.main.async { completion([]) }
                }
            }
        }

        let catchBlock: @convention(block) (JSValue) -> Void = { error in
            timeoutWorkItem.cancel()
            completionQueue.sync {
                guard !hasCompleted else { return }
                hasCompleted = true
                Logger.shared.log("Promise rejected of extractPages: \(String(describing: error.toString()))", type: "Error")
                DispatchQueue.main.async { completion([]) }
            }
        }

        let thenFunction = JSValue(object: thenBlock, in: context)
        let catchFunction = JSValue(object: catchBlock, in: context)
        promise.invokeMethod("then", withArguments: [thenFunction as Any])
        promise.invokeMethod("catch", withArguments: [catchFunction as Any])
    }
}
