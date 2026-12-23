//
//  FormattingTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 10/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Formatting")
struct FormattingTests {
    @Test("Playback time rolls hours over at 60 minutes")
    func playbackTime() {
        #expect(DurationFormat.playbackTime(0) == "0:00")
        #expect(DurationFormat.playbackTime(16) == "0:16")
        #expect(DurationFormat.playbackTime(205) == "3:25")
        #expect(DurationFormat.playbackTime(3599) == "59:59")
        #expect(DurationFormat.playbackTime(3600) == "1:00:00")
        #expect(DurationFormat.playbackTime(5601) == "1:33:21")
        #expect(DurationFormat.playbackTime(-1e300) == "0:00")
        #expect(DurationFormat.playbackTime(.nan) == "0:00")
        #expect(!DurationFormat.playbackTime(1e300).isEmpty)
    }

    @Test("Spoken durations sum their parts and return nil on overflow")
    func parseSpoken() {
        #expect(DurationFormat.parseSpoken("1 hr 23 mins") == 4980)
        #expect(DurationFormat.parseSpoken("45 mins") == 2700)
        #expect(DurationFormat.parseSpoken("2 hours") == 7200)
        #expect(DurationFormat.parseSpoken("Mar 3, 2026") == nil)
        #expect(DurationFormat.parseSpoken("9223372036854775807 hr") == nil)
        #expect(DurationFormat.parseSpoken("99999999999999999999 sec") == nil)
        #expect(DurationFormat.parseSpoken("9223372036854775807 sec 1 sec") == nil)
    }

    @Test("Compact counts scale by suffix and return nil when they don't fit")
    func parseCompactCount() {
        #expect(CountFormat.parseCompactCount("1.2M views") == 1_200_000)
        #expect(CountFormat.parseCompactCount("12,345 views") == 12_345)
        #expect(CountFormat.parseCompactCount("99999999999999999999T views") == nil)
        #expect(CountFormat.parseCompactCount("\(String(repeating: "9", count: 400)) views") == nil)
    }

    @Test("Clock parsing is anchored so counts never read as durations")
    func parseClock() {
        #expect(DurationFormat.parseClock("3:21") == 201)
        #expect(DurationFormat.parseClock("1:33:21") == 5601)
        #expect(DurationFormat.parseClock("1,234") == nil)
        #expect(DurationFormat.parseClock("2024") == nil)
        #expect(DurationFormat.parseClock("14K views") == nil)
        #expect(DurationFormat.parseClock("") == nil)
    }

    @Test("Renderer duration tries every known shape in order")
    func rendererDuration() {
        #expect(DurationFormat.parseRendererDuration(.empty) == 0)
        #expect(DurationFormat.parseRendererDuration(.converted(["lengthSeconds": "200"])) == 200)
        #expect(DurationFormat.parseRendererDuration(.converted(["lengthSeconds": 200])) == 200)
        #expect(DurationFormat.parseRendererDuration(.converted(["lengthSeconds": "-5"])) == 0)
        #expect(DurationFormat.parseRendererDuration(.converted(["lengthSeconds": -5])) == 0)
        #expect(DurationFormat.parseRendererDuration(.converted(["lengthSeconds": "99999999999999999999"])) == 0)
        #expect(
            DurationFormat.parseRendererDuration(.converted(["lengthText": ["runs": [["text": "3:25"]]]])) == 205
        )
        #expect(
            DurationFormat.parseRendererDuration(.converted([
                "badges": [["musicInlineBadgeRenderer": ["text": ["runs": [["text": "4:01"]]]]]]
            ])) == 241
        )
        #expect(
            DurationFormat.parseRendererDuration(.converted([
                "subtitle": ["runs": [["text": "Song"], ["text": " • "], ["text": "2:30"]]]
            ])) == 150
        )
        #expect(
            DurationFormat.parseRendererDuration(.converted([
                "subtitle": ["runs": [
                    ["text": "Video"], ["text": " • "], ["text": "Aria"],
                    ["text": " • "], ["text": "1:33:21"], ["text": " • "], ["text": "42K views"]
                ]]
            ])) == 5601
        )
        #expect(
            DurationFormat.parseRendererDuration(.converted([
                "flexColumns": [[
                    "musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "x"]]]]
                ], [
                    "musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [
                        ["text": "Artist"], ["text": " • "], ["text": "5:00"]
                    ]]]
                ]]
            ])) == 300
        )
        #expect(
            DurationFormat.parseRendererDuration(.converted([
                "fixedColumns": [[
                    "musicResponsiveListItemFixedColumnRenderer": ["text": ["runs": [["text": "1:00"]]]]
                ]]
            ])) == 60
        )
    }

    @Test("Community playlists skip radio, mixes and albums")
    func communityPlaylists() {
        func row(title: String, browseId: String) -> [String: Any] {
            ["musicResponsiveListItemRenderer": [
                "flexColumns": [
                    ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": title]]]]],
                    ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Playlist"]]]]]
                ],
                "navigationEndpoint": ["browseEndpoint": ["browseId": browseId]]
            ]]
        }
        let json: [String: Any] = ["contents": ["singleColumnBrowseResultsRenderer": ["tabs": [[
            "tabRenderer": ["content": ["sectionListRenderer": ["contents": [[
                "musicShelfRenderer": ["contents": [
                    row(title: "Gym", browseId: "VLPL1"),
                    row(title: "Radio", browseId: "RDAMVMx"),
                    row(title: "Mix", browseId: "OLAK5uy_x"),
                    row(title: "Album", browseId: "MPREb_x")
                ]]
            ]]]]]
        ]]]]]
        let playlists = LibraryBrowseParser.extractCommunityPlaylists(from: .converted(json))
        #expect(playlists.map(\.browseId) == ["VLPL1"])
        #expect(LibraryBrowseParser.normalizePlaylistId("VLPL1") == "PL1")
        #expect(LibraryBrowseParser.normalizePlaylistId("PL1") == "PL1")
    }
}
