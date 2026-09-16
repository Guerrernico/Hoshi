//
//  MangaJSController-Search.swift
//  Hoshi
//
//  Calls a manga module's `searchResults(keyword)` JS function — same
//  contract/shape as the video modules' own function of the same name (see
//  JSController-Search.swift), just against MangaJSController's context.
//

import JavaScriptCore

struct MangaSearchItem: Identifiable {
    let id = UUID()
    let title: String
    let imageUrl: String
    let href: String
}

extension MangaJSController {
    func fetchSearchResults(keyword: String, completion: @escaping ([MangaSearchItem]) -> Void) {
        if let exception = context.exception {
            Logger.shared.log("JavaScript exception: \(exception)", type: "Error")
            completion([])
            return
        }

        guard let searchResultsFunction = context.objectForKeyedSubscript("searchResults") else {
            Logger.shared.log("Search function not found in manga module", type: "Error")
            completion([])
            return
        }

        guard let promise = searchResultsFunction.call(withArguments: [keyword]) else {
            Logger.shared.log("Search function returned invalid response", type: "Error")
            completion([])
            return
        }

        let thenBlock: @convention(block) (JSValue) -> Void = { result in
            guard let jsonString = result.toString(), let data = jsonString.data(using: .utf8) else {
                Logger.shared.log("Invalid search result format", type: "Error")
                DispatchQueue.main.async { completion([]) }
                return
            }
            do {
                guard let array = try JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] else {
                    Logger.shared.log("Could not parse JSON search response", type: "Error")
                    DispatchQueue.main.async { completion([]) }
                    return
                }
                let items = array.compactMap { item -> MangaSearchItem? in
                    guard let title = item["title"] as? String,
                          let href = item["href"] as? String else { return nil }
                    return MangaSearchItem(title: title, imageUrl: item["image"] as? String ?? "", href: href)
                }
                DispatchQueue.main.async { completion(items) }
            } catch {
                Logger.shared.log("JSON parsing error: \(error)", type: "Error")
                DispatchQueue.main.async { completion([]) }
            }
        }

        let catchBlock: @convention(block) (JSValue) -> Void = { error in
            Logger.shared.log("Search operation failed: \(String(describing: error.toString()))", type: "Error")
            DispatchQueue.main.async { completion([]) }
        }

        let thenFunction = JSValue(object: thenBlock, in: context)
        let catchFunction = JSValue(object: catchBlock, in: context)
        promise.invokeMethod("then", withArguments: [thenFunction as Any])
        promise.invokeMethod("catch", withArguments: [catchFunction as Any])
    }
}
