//
//  YouTubeMusicWatchParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//


import Foundation
import Testing

@testable import SwiftyTube

private func playerJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

@Suite("YouTube Music watch parser")
struct YouTubeMusicWatchParserTests {
    @Test("player response yields song info")
    func watchInfo() {
        let json = playerJSON(#"""
        { "videoDetails": {
            "videoId": "v1",
            "title": "Song Title",
            "author": "The Artist",
            "channelId": "UCartist",
            "lengthSeconds": "213",
            "thumbnail": { "thumbnails": [
                { "url": "small", "width": 1, "height": 1 },
                { "url": "large", "width": 1200, "height": 1200 }
            ] }
        },
        "microformat": { "playerMicroformatRenderer": {
            "ownerChannelName": "Fallback Name"
        } } }
        """#)
        let info = YouTubeMusicWatchParser.watch(in: json)
        #expect(info?.title == "Song Title")
        #expect(info?.artistName == "The Artist")
        #expect(info?.artistBrowseId == "UCartist")
        #expect(info?.durationSeconds == 213)
        #expect(info?.thumbnailUrl == "large")
    }

    @Test("falls back to microformat author and thumbnail")
    func microformatFallback() {
        let json = playerJSON(#"""
        { "videoDetails": {
            "videoId": "v2", "title": "T", "lengthSeconds": "10"
        },
        "microformat": { "playerMicroformatRenderer": {
            "ownerChannelName": "Micro Artist",
            "thumbnail": { "thumbnails": [{ "url": "micro" }] }
        } } }
        """#)
        let info = YouTubeMusicWatchParser.watch(in: json)
        #expect(info?.artistName == "Micro Artist")
        #expect(info?.thumbnailUrl == "micro")
    }

    @Test("non-player responses yield nil")
    func rejectsOthers() {
        #expect(YouTubeMusicWatchParser.watch(in: [:]) == nil)
        #expect(YouTubeMusicWatchParser.watch(in: ["contents": [:]]) == nil)
        #expect(YouTubeMusicWatchParser.watch(in: ["videoDetails": ["lengthSeconds": "5"]]) == nil)
    }
}
