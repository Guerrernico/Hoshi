//
//  ComicVineModels.swift
//  Hoshi
//
//  Response shapes for Comic Vine (comicvine.gamespot.com/api) — searches
//  its "volume" resource (a comic book series, e.g. "Batman (2016)"), which
//  fits a title search much better than individual issues would.
//

import Foundation

struct ComicVineSearchResponse: Codable {
    let results: [ComicVineVolume]
}

struct ComicVineVolume: Codable, Identifiable {
    let id: Int
    let name: String
    let startYear: String?
    let countOfIssues: Int?
    let publisher: ComicVinePublisher?
    let image: ComicVineImage?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case id, name, publisher, image, description
        case startYear = "start_year"
        case countOfIssues = "count_of_issues"
    }
}

struct ComicVinePublisher: Codable {
    let name: String?
}

struct ComicVineImage: Codable {
    let mediumUrl: String?
    let smallUrl: String?

    enum CodingKeys: String, CodingKey {
        case mediumUrl = "medium_url"
        case smallUrl = "small_url"
    }
}
