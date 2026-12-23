//
//  YouTubePlaylistPanelParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Playlist panel")
struct YouTubePlaylistPanelParserTests {
    private func item(_ id: String, _ title: String) -> [String: Any] {
        ["playlistPanelVideoRenderer": [
            "videoId": id,
            "title": ["simpleText": title],
            "lengthText": ["simpleText": "3:34"],
            "shortBylineText": ["runs": [["text": "Rick Astley"]]],
            "navigationEndpoint": ["watchEndpoint": ["videoId": id, "playlistId": "RDdQw4w9WgXcQ"]]
        ]]
    }

    @Test("A mix's panel reads its videos in order, where playback is, and that it goes on")
    func mix() throws {
        let json: [String: Any] = ["contents": ["twoColumnWatchNextResults": [
            "results": ["results": ["contents": [["compactVideoRenderer": ["videoId": "related01xx"]]]]],
            "playlist": ["playlist": [
                "title": "Mix - Rick Astley - Never Gonna Give You Up",
                "playlistId": "RDdQw4w9WgXcQ",
                "currentIndex": 1,
                "isInfinite": true,
                "contents": [item("dQw4w9WgXcQ", "Never Gonna Give You Up"), item("yPYZpwSpKmA", "Together Forever")]
            ]]
        ]]]
        let panel = try #require(YouTubePlaylistPanelParser.panel(in: .converted(json)))
        #expect(panel.playlistId == "RDdQw4w9WgXcQ")
        #expect(panel.title == "Mix - Rick Astley - Never Gonna Give You Up")
        #expect(panel.videos.map(\.videoId) == ["dQw4w9WgXcQ", "yPYZpwSpKmA"])
        #expect(panel.videos.first?.title == "Never Gonna Give You Up")
        #expect(panel.currentIndex == 1)
        #expect(panel.isInfinite)
    }

    @Test("A watch page without a playlist has no panel")
    func none() {
        #expect(YouTubePlaylistPanelParser.panel(in: .converted(["contents": ["twoColumnWatchNextResults": [:]]])) == nil)
    }

    @Test("Mixes are told apart by their RD prefix, with or without VL")
    func isMix() {
        #expect(YouTubeFeeds.isMix("RDdQw4w9WgXcQ"))
        #expect(YouTubeFeeds.isMix("VLRDMM"))
        #expect(!YouTubeFeeds.isMix("PLx0sYbCqOb8TBPRdmBHs5Iftvv9TPboYG"))
        #expect(!YouTubeFeeds.isMix("WL"))
    }
}
