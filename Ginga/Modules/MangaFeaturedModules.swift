//
//  MangaFeaturedModules.swift
//  Hoshi
//
//  Mangaworld.mx, the one manga module shipped with Hoshi — installed
//  automatically once, the first time MangaServiceManager runs (see
//  bootstrapFeaturedModulesIfNeeded), same as the video side's own three
//  featured modules. Its script (MangaModuleScripts/mangaworld.js, written
//  for this) is hosted in this same repo and fetched from its raw URL,
//  matching how the video modules' scripts are hosted externally and
//  downloaded rather than embedded inline.
//
//  Search/chapter-list/page-list HTML shapes verified against live
//  responses before writing the script.
//

import Foundation

enum MangaFeaturedModules {
    static let all: [MangaServiceMetadata] = [
        MangaServiceMetadata(
            sourceName: "Mangaworld",
            author: .init(name: "Hoshi", icon: ""),
            iconUrl: "https://www.mangaworld.mx/favicon.ico",
            version: "1.0.0",
            language: "Italian",
            baseUrl: "https://www.mangaworld.mx",
            searchBaseUrl: "https://www.mangaworld.mx/archive?keyword=%s",
            scriptUrl: "https://raw.githubusercontent.com/Guerrernico/Hoshi/main/MangaModuleScripts/mangaworld.js"
        )
    ]
}
