//
//  AlgorithmManager.swift
//  Hoshi
//
//  Ported verbatim from LunaNew — scores how well a module's search result
//  title matches the TMDB title, used to rank/flag results in the module
//  picker sheet.
//

import Foundation

enum SimilarityAlgorithm: String, CaseIterable {
    case hybrid = "hybrid"
    case jaroWinkler = "jaro_winkler"
    case levenshtein = "levenshtein"

    var displayName: String {
        switch self {
        case .hybrid:
            return "Ibrido"
        case .jaroWinkler:
            return "Somiglianza Jaro-Winkler"
        case .levenshtein:
            return "Distanza di Levenshtein"
        }
    }

    var description: String {
        switch self {
        case .hybrid:
            return "Combina entrambi gli algoritmi per un abbinamento ottimale su stringhe di ogni tipo e lunghezza."
        case .jaroWinkler:
            return "Utile per nomi, titoli o stringhe brevi dove conta la somiglianza del prefisso."
        case .levenshtein:
            return "Utile quando servono differenze precise su tutto il testo disponibile."
        }
    }
}

class AlgorithmManager: ObservableObject {
    static let shared = AlgorithmManager()

    @Published var selectedAlgorithm: SimilarityAlgorithm {
        didSet {
            UserDefaults.standard.set(selectedAlgorithm.rawValue, forKey: "selectedSimilarityAlgorithm")
        }
    }

    private init() {
        let savedAlgorithm = UserDefaults.standard.string(forKey: "selectedSimilarityAlgorithm") ?? SimilarityAlgorithm.hybrid.rawValue
        self.selectedAlgorithm = SimilarityAlgorithm(rawValue: savedAlgorithm) ?? .hybrid
    }

    func calculateSimilarity(original: String, result: String) -> Double {
        guard !original.isEmpty && !result.isEmpty else {
            return original.isEmpty && result.isEmpty ? 1.0 : 0.0
        }

        let cleanOriginal = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanResult = result.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanOriginal.isEmpty && !cleanResult.isEmpty else {
            return cleanOriginal.isEmpty && cleanResult.isEmpty ? 1.0 : 0.0
        }

        switch selectedAlgorithm {
        case .levenshtein:
            return LevenshteinDistance.calculateSimilarity(original: cleanOriginal, result: cleanResult)
        case .jaroWinkler:
            return JaroWinklerSimilarity.calculateSimilarity(original: cleanOriginal, result: cleanResult)
        case .hybrid:
            return HybridSimilarity.calculateSimilarity(original: cleanOriginal, result: cleanResult)
        }
    }
}
