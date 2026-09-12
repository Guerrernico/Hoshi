//
//  FeaturedModules.swift
//  Hoshi
//
//  The three ready-made LunaNew modules provided for Hoshi — same manifests
//  as their module.json files, just declared in Swift instead of fetched
//  from a URL so there's a one-tap "add" list even before the user has any
//  module URL of their own to paste in.
//

import Foundation

enum FeaturedModules {
    static let all: [ServiceMetadata] = [
        ServiceMetadata(
            sourceName: "AnimeUnity",
            author: .init(name: "sobet", icon: "https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRQPQ1qIiALbM3xDWGsuJzu6ItaQGwb9ICRRw&s"),
            iconUrl: "https://raw.githubusercontent.com/cranci1/Ryu/2f10226aa087154974a70c1ec78aa83a47daced9/Ryu/Assets.xcassets/Sources/AnimeUnity.imageset/apple-touch-icon.jpg",
            version: "1.1.1",
            language: "Italian",
            baseUrl: "https://animeunity.so",
            streamType: "mp4",
            quality: "720p",
            searchBaseUrl: "https://www.animeunity.so/archivio?title=%s",
            scriptUrl: "https://git.luna-app.eu/sobet/sources/raw/branch/main/AnimeUnity/animeunity.js",
            softsub: nil,
            multiStream: nil,
            multiSubs: nil,
            type: "anime",
            novel: nil,
            settings: nil
        ),
        ServiceMetadata(
            sourceName: "AnimeWorld",
            author: .init(name: "sobet", icon: "https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRQPQ1qIiALbM3xDWGsuJzu6ItaQGwb9ICRRw&s"),
            iconUrl: "https://raw.githubusercontent.com/cranci1/Ryu/d48d716ec6c5ef9ae7b3711c117f920b0c7eb1ce/Ryu/Assets.xcassets/Sources/AnimeWorld.imageset/animeworld.png",
            version: "1.1.1",
            language: "Italian",
            baseUrl: "https://animeworld.ac/",
            streamType: "MP4",
            quality: "1080p",
            searchBaseUrl: "https://www.animeworld.ac/search?keyword=%s",
            scriptUrl: "https://git.luna-app.eu/sobet/sources/raw/branch/main/AnimeWorld/animeworld.js",
            softsub: nil,
            multiStream: nil,
            multiSubs: nil,
            type: "anime",
            novel: nil,
            settings: nil
        ),
        ServiceMetadata(
            sourceName: "StreamingUnity",
            author: .init(name: "sobet & alessio", icon: "https://encrypted-tbn0.gstatic.com/images?q=tbn:ANd9GcRQPQ1qIiALbM3xDWGsuJzu6ItaQGwb9ICRRw&s"),
            iconUrl: "https://play-lh.googleusercontent.com/-BHc2mPj6oRWk0cjwMn5oYSd7rYl5RW1xn8BWdizIHBuh4cBQ6ev_EsxmA4Trt0o2jQ",
            version: "10000000",
            language: "Italian",
            baseUrl: "https://streamingcommunityz.us/it",
            streamType: "HLS",
            quality: "1080p",
            searchBaseUrl: "https://streamingcommunityz.us/it/archive?title=%s",
            scriptUrl: "https://git.luna-app.eu/sobet/sources/raw/branch/main/StreamingUnity/script.js",
            softsub: nil,
            multiStream: nil,
            multiSubs: nil,
            type: "shows/movies",
            novel: nil,
            settings: true
        )
    ]
}
