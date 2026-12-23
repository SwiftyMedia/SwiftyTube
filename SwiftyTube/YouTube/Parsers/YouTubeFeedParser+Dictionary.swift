//
//  YouTubeFeedParser+Dictionary.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

/// The feed parser for code that still reads `[String: Any]`; each call reads the page again, so prefer a `JSONNode`
@available(*, deprecated, message: "Read the page as a JSONNode")
public extension YouTubeFeedParser {
    static func videos(in json: [String: Any]) -> [YouTubeVideo] {
        node(json).map { videos(in: $0) } ?? []
    }

    static func channels(in json: [String: Any]) -> [YouTubeChannel] {
        node(json).map { channels(in: $0) } ?? []
    }

    static func playlists(in json: [String: Any]) -> [YouTubePlaylist] {
        node(json).map { playlists(in: $0) } ?? []
    }

    static func shelves(in json: [String: Any]) -> [YouTubeShelf] {
        node(json).map { shelves(in: $0) } ?? []
    }

    static func searchResults(in json: [String: Any]) -> YouTubeSearchResults {
        node(json).map { searchResults(in: $0) } ?? YouTubeSearchResults()
    }

    static func shortsSequence(in json: [String: Any]) -> YouTubeShortsPage {
        node(json).map { shortsSequence(in: $0) } ?? YouTubeShortsPage()
    }

    static func continuation(in json: [String: Any]) -> String? {
        node(json).flatMap { continuation(in: $0) }
    }

    static func setVideoId(forVideoId videoId: String, in json: [String: Any]) -> String? {
        node(json).flatMap { setVideoId(forVideoId: videoId, in: $0) }
    }

    static func playlistVideoCount(in json: [String: Any]) -> Int? {
        node(json.filter { $0.key == "sidebar" || $0.key == "header" }).flatMap { playlistVideoCount(in: $0) }
    }

    static func playlistTitle(in json: [String: Any]) -> String? {
        node(json.filter { $0.key == "metadata" || $0.key == "header" }).flatMap { playlistTitle(in: $0) }
    }
}

extension YouTubeFeedParser {
    private static func node(_ json: [String: Any]) -> JSONNode? { try? JSONNode(dictionary: json) }
}
