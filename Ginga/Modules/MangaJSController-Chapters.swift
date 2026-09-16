//
//  MangaJSController-Chapters.swift
//  Hoshi
//
//  Calls a manga module's `extractChapters(url)` JS function — the manga
//  counterpart to the video modules' extractEpisodes: given a manga's own
//  page URL (from a search result's href), returns every chapter it lists.
//

import JavaScriptCore

struct MangaChapterLink: Identifiable {
    var id: String { href }
    let number: Double
    let href: String
    let date: String?
}

extension MangaJSController {
    func fetchChapters(url: String, completion: @escaping ([MangaChapterLink]) -> Void) {
        if let exception = context.exception {
            Logger.shared.log("JavaScript exception: \(exception)", type: "Error")
            completion([])
            return
        }

        guard let extractChaptersFunction = context.objectForKeyedSubscript("extractChapters") else {
            Logger.shared.log("No JavaScript function extractChapters found", type: "Error")
            completion([])
            return
        }

        guard let promise = extractChaptersFunction.call(withArguments: [url]) else {
            Logger.shared.log("extractChapters did not return a Promise", type: "Error")
            completion([])
            return
        }

        var hasCompleted = false
        let completionQueue = DispatchQueue(label: "manga.chapters.completion")

        let timeoutWorkItem = DispatchWorkItem {
            Logger.shared.log("Timeout for extractChapters", type: "Warning")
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
                    guard let array = try JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] else {
                        DispatchQueue.main.async { completion([]) }
                        return
                    }
                    let chapters = array.compactMap { item -> MangaChapterLink? in
                        guard let href = item["href"] as? String else { return nil }
                        let number = (item["number"] as? NSNumber)?.doubleValue ?? Double(item["number"] as? String ?? "") ?? 0
                        return MangaChapterLink(number: number, href: href, date: item["date"] as? String)
                    }
                    DispatchQueue.main.async { completion(chapters) }
                } catch {
                    Logger.shared.log("JSON parsing error of extractChapters: \(error)", type: "Error")
                    DispatchQueue.main.async { completion([]) }
                }
            }
        }

        let catchBlock: @convention(block) (JSValue) -> Void = { error in
            timeoutWorkItem.cancel()
            completionQueue.sync {
                guard !hasCompleted else { return }
                hasCompleted = true
                Logger.shared.log("Promise rejected of extractChapters: \(String(describing: error.toString()))", type: "Error")
                DispatchQueue.main.async { completion([]) }
            }
        }

        let thenFunction = JSValue(object: thenBlock, in: context)
        let catchFunction = JSValue(object: catchBlock, in: context)
        promise.invokeMethod("then", withArguments: [thenFunction as Any])
        promise.invokeMethod("catch", withArguments: [catchFunction as Any])
    }
}
