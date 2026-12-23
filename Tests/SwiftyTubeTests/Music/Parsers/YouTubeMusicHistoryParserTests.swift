//
//  YouTubeMusicHistoryParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube Music history parser")
struct YouTubeMusicHistoryParserTests {
    private static func flexColumn(_ text: String) -> [String: Any] {
        ["musicResponsiveListItemFlexColumnRenderer": [
            "text": ["runs": [["text": text]]]
        ]]
    }

    private static func item(
        videoId: String,
        title: String,
        artist: String,
        removeToken: String? = nil
    ) -> [String: Any] {
        var menuItems: [[String: Any]] = []
        if let removeToken {
            menuItems = [["menuServiceItemRenderer": [
                "text": ["runs": [["text": "Remove from history"]]],
                "serviceEndpoint": ["feedbackEndpoint": ["feedbackToken": removeToken]]
            ]]]
        }
        return ["musicResponsiveListItemRenderer": [
            "playlistItemData": ["videoId": videoId],
            "flexColumns": [flexColumn(title), flexColumn(artist)],
            "menu": ["menuRenderer": ["items": menuItems]]
        ]]
    }

    private static func page(_ shelves: [[String: Any]]) -> [String: Any] {
        ["contents": ["sectionListRenderer": ["contents": shelves]]]
    }

    private static func shelf(title: String, items: [[String: Any]]) -> [String: Any] {
        ["musicShelfRenderer": [
            "title": ["runs": [["text": title]]],
            "contents": items
        ]]
    }

    @Test("shelves become dated sections with parsed songs and tokens")
    func sections() {
        let json = Self.page([
            Self.shelf(title: "Today", items: [
                Self.item(videoId: "v1", title: "Song One", artist: "Artist A", removeToken: "TOK_1"),
                Self.item(videoId: "v2", title: "Song Two", artist: "Artist B")
            ]),
            Self.shelf(title: "October 2026", items: [
                Self.item(videoId: "v3", title: "Old Song", artist: "Artist C", removeToken: "TOK_3")
            ])
        ])
        let result = YouTubeMusicHistoryParser.page(in: .converted(json))
        #expect(result.sections.count == 2)
        #expect(result.sections[0].title == "Today")
        #expect(result.sections[0].items.count == 2)
        #expect(result.sections[0].items[0].song.videoId == "v1")
        #expect(result.sections[0].items[0].song.title == "Song One")
        #expect(result.sections[0].items[0].song.artists == ["Artist A"])
        #expect(result.sections[0].items[0].removeToken == "TOK_1")
        #expect(result.sections[0].items[1].removeToken == nil)
        #expect(result.sections[1].title == "October 2026")
        #expect(result.sections[1].items[0].removeToken == "TOK_3")
    }

    @Test("empty shelves are dropped")
    func emptyShelves() {
        let json = Self.page([Self.shelf(title: "Empty", items: [])])
        #expect(YouTubeMusicHistoryParser.page(in: .converted(json)).sections.isEmpty)
    }
}
