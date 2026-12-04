//
//  YouTubeTranscriptTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube transcript")
struct YouTubeTranscriptTests {
    @Test("JSON3 events become segments and skip empty ones")
    func json3() throws {
        let json = #"""
        {"events":[
            {"tStartMs":0,"dDurationMs":1200,"segs":[{"utf8":"Hello "},{"utf8":"there"}]},
            {"tStartMs":1200,"dDurationMs":300,"segs":[{"utf8":"\n"}]},
            {"tStartMs":1500,"segs":[{"utf8":"Second line"}]}
        ]}
        """#
        let segments = YouTubeTranscript.segments(fromJSON3: Data(json.utf8))
        #expect(segments.count == 2)
        #expect(segments[0].text == "Hello there")
        #expect(segments[0].startMilliseconds == 0)
        #expect(segments[0].durationMilliseconds == 1200)
        #expect(segments[1].text == "Second line")
        #expect(segments[1].durationMilliseconds == nil)
    }

    @Test("A styled upload's per-pen copies of a cue become one line, without zero-width padding")
    func styledDuplicates() throws {
        // Shaped like a creator-uploaded track (Dec 2026): each cue is sent
        // once per outline pen, and words are padded with U+200B.
        let json = #"""
        {"events":[
            {"tStartMs":0,"dDurationMs":41434,"id":1,"wpWinPosId":1,"wsWinStyleId":1},
            {"tStartMs":41434,"dDurationMs":1599,"segs":[{"utf8":"\u200b","pPenId":1},
                {"utf8":"\u200b \u200bParis ","pPenId":5},{"utf8":"amazing.","pPenId":5},{"utf8":"\u200b \u200b","pPenId":5}]},
            {"tStartMs":41434,"dDurationMs":1599,"segs":[{"utf8":"\u200b","pPenId":1},
                {"utf8":"\u200b \u200bParis ","pPenId":6},{"utf8":"amazing.","pPenId":6},{"utf8":"\u200b \u200b","pPenId":6}]},
            {"tStartMs":43100,"segs":[{"utf8":"\u200b \u200bIt was ","pPenId":5},
                {"utf8":"our anniversary. \u200b \u200b\n\u200b \u200bCity of love!","pPenId":5}]},
            {"tStartMs":43100,"segs":[{"utf8":"\u200b \u200bIt was ","pPenId":6},
                {"utf8":"our anniversary. \u200b \u200b\n\u200b \u200bCity of love!","pPenId":6}]},
            {"tStartMs":45000,"segs":[{"utf8":"Paris amazing."}]}
        ]}
        """#
        let segments = YouTubeTranscript.segments(fromJSON3: Data(json.utf8))
        #expect(segments.map(\.text) == ["Paris amazing.", "It was our anniversary.\nCity of love!", "Paris amazing."])
        #expect(segments.map(\.startMilliseconds) == [41434, 43100, 45000])
    }

    @Test("Malformed JSON3 yields no segments")
    func malformed() {
        #expect(YouTubeTranscript.segments(fromJSON3: Data("nope".utf8)).isEmpty)
        #expect(YouTubeTranscript.segments(fromJSON3: Data(#"{"events":{}}"#.utf8)).isEmpty)
    }

    @Test("json3URL appends fmt without dropping the query")
    func json3URL() {
        let url = YouTubeTranscript.json3URL(from: "https://www.youtube.com/api/timedtext?v=abc&lang=en")
        #expect(url?.contains("v=abc") == true)
        #expect(url?.contains("fmt=json3") == true)
        #expect(YouTubeTranscript.json3URL(from: "not a url") == nil)
    }
}
