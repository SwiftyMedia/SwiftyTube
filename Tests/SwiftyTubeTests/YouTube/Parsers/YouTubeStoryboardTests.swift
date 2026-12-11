//
//  YouTubeStoryboardTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Storyboard spec")
struct YouTubeStoryboardTests {
    private let spec = [
        "https://i.ytimg.com/sb/abc123/storyboard3_L$L/$N.jpg?sqp=xyz",
        "48#27#100#10#10#0#default#rs$A0",
        "80#45#100#10#10#2000#M$M#rs$A1",
        "160#90#100#5#5#2000#M$M#rs$A2",
        "320#180#100#3#3#2000#M$M#rs$A3"
    ].joined(separator: "|")

    private func level(_ number: Int) throws -> YouTubeStoryboard.Level {
        try #require(YouTubeStoryboard(spec: spec)).levels[number]
    }

    @Test("Reads every level and fills in its sheet address")
    func parsesLevels() throws {
        let storyboard = try #require(YouTubeStoryboard(spec: spec))
        #expect(storyboard.levels.count == 4)
        #expect(storyboard.largest?.frameWidth == 320)

        let medium = storyboard.levels[2]
        #expect(medium.frameHeight == 90)
        #expect(medium.intervalMilliseconds == 2000)
        #expect(medium.sheetURLTemplate == "https://i.ytimg.com/sb/abc123/storyboard3_L2/M$M.jpg?sqp=xyz&sigh=rs$A2")
        #expect(medium.sheetCount == 4)

        let large = storyboard.levels[3]
        #expect(large.sheetCount == 12)
        #expect(large.sheetURL(11)?.absoluteString
            == "https://i.ytimg.com/sb/abc123/storyboard3_L3/M11.jpg?sqp=xyz&sigh=rs$A3")
    }

    @Test("Finds a frame by the level's interval")
    func frameByInterval() throws {
        let medium = try level(2)

        let later = try #require(medium.frame(at: 61, duration: 200))
        #expect(later.sheetURL.absoluteString.contains("/M1.jpg"))
        #expect((later.x, later.y, later.width, later.height) == (0, 90, 160, 90))

        let early = try #require(medium.frame(at: 9.9, duration: 200))
        #expect(early.sheetURL.absoluteString.contains("/M0.jpg"))
        #expect((early.x, early.y) == (640, 0))
    }

    @Test("Spreads frames over the video when there's no interval")
    func frameSpreadOverVideo() throws {
        let frame = try #require(try level(0).frame(at: 50, duration: 200))
        #expect(frame.sheetURL.absoluteString == "https://i.ytimg.com/sb/abc123/storyboard3_L0/default.jpg?sqp=xyz&sigh=rs$A0")
        #expect((frame.x, frame.y, frame.width, frame.height) == (240, 54, 48, 27))
    }

    @Test("Keeps times past either end on the first or last frame")
    func clampsTimes() throws {
        let large = try level(3)

        let last = try #require(large.frame(at: 10_000, duration: 200))
        #expect(last.sheetURL.absoluteString.contains("/M11.jpg"))
        #expect((last.x, last.y) == (0, 0))

        let first = try #require(large.frame(at: -5, duration: 200))
        #expect(first.sheetURL.absoluteString.contains("/M0.jpg"))
        #expect((first.x, first.y) == (0, 0))

        #expect(large.frame(at: .nan, duration: 200) == nil)
        #expect(try level(0).frame(at: 10, duration: 0) == nil)
    }

    @Test("Huge or endless times land on the first or last frame instead of trapping")
    func extremeTimes() throws {
        let spread = try level(0)
        let last = try #require(spread.frame(at: .greatestFiniteMagnitude, duration: 200))
        #expect((last.x, last.y) == (432, 243))
        let first = try #require(spread.frame(at: -.greatestFiniteMagnitude, duration: 200))
        #expect((first.x, first.y) == (0, 0))
        // A tiny step makes seconds / step overflow to infinity
        #expect(spread.frame(at: 1e10, duration: 1e-298) == last)
        #expect(spread.frame(at: 10, duration: .infinity) == nil)
        #expect(spread.frame(at: 10, duration: .nan) == nil)
    }

    @Test("Rejects a level whose numbers would overflow the sheet math")
    func rejectsAbsurdSizes() throws {
        let huge = "https://x.test/sb/L$L/$N.jpg|160#90#100#4294967296#4294967296#1000#M$M#s"
        #expect(YouTubeStoryboard(spec: huge) == nil)
        let mixed = try #require(YouTubeStoryboard(spec: huge + "|80#45#10#5#2#500#M$M#s"))
        #expect(mixed.levels.map(\.frameWidth) == [80])
    }

    @Test("Skips a broken level but keeps the next one's number")
    func skipsBrokenLevel() throws {
        let storyboard = try #require(YouTubeStoryboard(spec: "https://x.test/sb/L$L/$N.jpg?a=1|bad|160#90#10#5#5#1000#M$M#s"))
        #expect(storyboard.levels.count == 1)
        #expect(storyboard.levels[0].sheetURLTemplate == "https://x.test/sb/L1/M$M.jpg?a=1&sigh=s")
    }

    @Test("Completes an address without a scheme or query")
    func completesAddress() throws {
        let storyboard = try #require(YouTubeStoryboard(spec: "//i.ytimg.com/sb/L$L/$N.jpg|80#45#10#5#2#500#M$M#s"))
        #expect(storyboard.levels[0].sheetURLTemplate == "https://i.ytimg.com/sb/L0/M$M.jpg?sigh=s")
    }

    @Test("Has no storyboard without a usable level")
    func rejectsEmptySpecs() {
        #expect(YouTubeStoryboard(spec: "") == nil)
        #expect(YouTubeStoryboard(spec: "https://x.test/sb.jpg") == nil)
        #expect(YouTubeStoryboard(spec: "https://x.test/sb.jpg|0#0#0#0#0#0#d#s") == nil)
    }

    @Test("Decodes the spec with the playable response")
    func decodesPlayerResponse() throws {
        let body: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "storyboards": ["playerStoryboardSpecRenderer": ["spec": spec]]
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let response = try JSONDecoder().decode(PlayerResponse.self, from: data)
        #expect(response.storyboard?.levels.count == 4)

        let bare = try JSONDecoder().decode(PlayerResponse.self, from: Data(#"{"playabilityStatus":{"status":"OK"}}"#.utf8))
        #expect(bare.storyboard == nil)
    }

    @Test("A changed storyboard or loudness shape doesn't fail the player decode")
    func lenientPlayerResponse() throws {
        let body: [String: Any] = [
            "playabilityStatus": ["status": "OK"],
            "streamingData": ["formats": [["itag": 18]]],
            "storyboards": ["playerStoryboardSpecRenderer": ["spec": 42]],
            "playerConfig": ["audioConfig": ["loudnessDb": "loud"]]
        ]
        let response = try JSONDecoder().decode(PlayerResponse.self, from: JSONSerialization.data(withJSONObject: body))
        #expect(response.isPlayable)
        #expect(response.streamingData?.formats?.first?.itag == 18)
        #expect(response.storyboard == nil)
        #expect(response.loudnessDb(of: nil) == nil)

        let reshaped = #"{"playabilityStatus":{"status":"OK"},"storyboards":"none","playerConfig":[1]}"#
        let bare = try JSONDecoder().decode(PlayerResponse.self, from: Data(reshaped.utf8))
        #expect(bare.isPlayable)
        #expect(bare.storyboard == nil)
        #expect(bare.playerConfig?.audioConfig == nil)
    }

    @Test("Reads the spec from a player response")
    func readsPlayerResponse() {
        let json: [String: Any] = ["storyboards": ["playerStoryboardSpecRenderer": ["spec": spec]]]
        #expect(YouTubeWatchParser.storyboard(in: json)?.levels.count == 4)

        let live: [String: Any] = ["storyboards": ["playerLiveStoryboardSpecRenderer": ["spec": spec]]]
        #expect(YouTubeWatchParser.storyboard(in: live) == nil)
        #expect(YouTubeWatchParser.storyboard(in: [:]) == nil)
    }
}
