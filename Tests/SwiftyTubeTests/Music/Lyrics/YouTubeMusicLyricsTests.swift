//
//  YouTubeMusicLyricsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube Music lyrics")
struct YouTubeMusicLyricsTests {
    private func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func tab(_ browseId: String, unselectable: Bool = false) -> String {
        #"{"tabRenderer":{"unselectable":\#(unselectable),"endpoint":{"browseEndpoint":{"browseId":"\#(browseId)"}}}}"#
    }

    @Test("The Lyrics tab's browse id, unless the tab is marked unselectable")
    func lyricsTab() throws {
        let watch = try json(#"{"contents":{"tabs":[\#(tab("MPTRt_up")),\#(tab("MPLYt_abc"))]}}"#)
        #expect(YouTubeMusicLyricsParser.lyricsBrowseId(in: .converted(watch)) == "MPLYt_abc")

        let noLyrics = try json(#"{"contents":{"tabs":[\#(tab("MPLYt_abc", unselectable: true))]}}"#)
        #expect(YouTubeMusicLyricsParser.lyricsBrowseId(in: .converted(noLyrics)) == nil)
    }

    @Test("Plain lyrics keep their source")
    func plain() throws {
        let page = try json("""
        {"contents":{"sectionListRenderer":{"contents":[{"musicDescriptionShelfRenderer":{
          "description":{"runs":[{"text":"First line\\nSecond line"}]},
          "footer":{"runs":[{"text":"Source: Musixmatch"}]}}}]}}}
        """)
        let lyrics = try #require(YouTubeMusicLyricsParser.plainLyrics(in: .converted(page)))
        #expect(lyrics.text == "First line\nSecond line")
        #expect(lyrics.source == "Source: Musixmatch")
        #expect(!lyrics.isSynced)
    }

    @Test("Timed lyrics in seconds, skipping lines without timing")
    func synced() throws {
        let page = try json("""
        {"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{"timedLyricsModel":{
          "lyricsData":{"sourceMessage":"Source: LyricFind","timedLyricsData":[
            {"lyricLine":"♪","cueRange":{"startTimeMilliseconds":"0","endTimeMilliseconds":"1500"}},
            {"lyricLine":"Hello","cueRange":{"startTimeMilliseconds":"1500","endTimeMilliseconds":"4000"}},
            {"lyricLine":"Lost"}
          ]}}}}}}}}}
        """)
        let lyrics = try #require(YouTubeMusicLyricsParser.appLyrics(in: .converted(page)))
        #expect(lyrics.lines.map(\.text) == ["♪", "Hello"])
        #expect(lyrics.lines.last?.start == 1.5)
        #expect(lyrics.lines.last?.end == 4)
        #expect(lyrics.source == "Source: LyricFind")
        #expect(YouTubeMusicLyricsParser.appLyrics(in: .converted(try json(#"{"contents":{}}"#))) == nil)
    }

    @Test("A page with no timing still gives its lines as plain lyrics")
    func staticLayout() throws {
        let page = try json("""
        {"frameworkUpdates":{"timedLyricsModel":{"lyricsData":{"staticLayout":true,"sourceMessage":"Source: Musixmatch",
          "timedLyricsData":[{"lyricLine":"First line"},{"lyricLine":"Second line"}]}}}}
        """)
        let lyrics = try #require(YouTubeMusicLyricsParser.appLyrics(in: .converted(page)))
        #expect(lyrics.text == "First line\nSecond line")
        #expect(!lyrics.isSynced)
        #expect(lyrics.source == "Source: Musixmatch")
    }
}
