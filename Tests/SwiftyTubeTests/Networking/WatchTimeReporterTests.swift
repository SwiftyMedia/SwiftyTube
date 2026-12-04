//
//  WatchTimeReporterTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Watch-time reporting: what was watched and when to ping")
struct WatchTimeReporterTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// Plays from `from` to `to` in one-second ticks starting at `second`;
    /// returns the played-seconds marks where a ping came due.
    private func play(
        _ tracker: inout WatchTimeTracker,
        from: Double,
        to: Double,
        startingAt second: inout Double,
        speed: Double = 1
    ) -> [Double] {
        var due: [Double] = []
        var position = from
        while position <= to {
            let now = start.addingTimeInterval(second)
            if tracker.update(position: position, isPlaying: true, speed: speed, now: now) != nil {
                due.append(tracker.playedSeconds)
            }
            position += speed
            second += 1
        }
        return due
    }

    @Test("Pings come after 10, 20 and 30 seconds of playback, then every 40")
    func schedule() {
        var tracker = WatchTimeTracker()
        var second: Double = 0
        let due = play(&tracker, from: 0, to: 120, startingAt: &second)
        #expect(due == [10, 20, 30, 70, 110])
    }

    @Test("Each ping reports the stretch since the last one")
    func segmentsBetweenPings() {
        var tracker = WatchTimeTracker()
        var second: Double = 0
        _ = play(&tracker, from: 0, to: 10, startingAt: &second)
        #expect(tracker.takeSegments(endingAt: 10) == [0...10])
        _ = play(&tracker, from: 11, to: 20, startingAt: &second)
        #expect(tracker.takeSegments(endingAt: 20) == [10...20])
    }

    @Test("A seek ends one stretch and starts another; skipped time doesn't count")
    func seek() {
        var tracker = WatchTimeTracker()
        var second: Double = 0
        _ = play(&tracker, from: 0, to: 5, startingAt: &second)
        _ = play(&tracker, from: 60, to: 65, startingAt: &second)
        #expect(tracker.takeSegments(endingAt: 65) == [0...5, 60...65])
        #expect(tracker.playedSeconds == 10)
    }

    @Test("Pausing closes the stretch and asks for a ping")
    func pause() {
        var tracker = WatchTimeTracker()
        var second: Double = 0
        _ = play(&tracker, from: 0, to: 4, startingAt: &second)
        let state = tracker.update(position: 4.5, isPlaying: false, speed: 1, now: start.addingTimeInterval(second))
        #expect(state == .paused)
        #expect(tracker.takeSegments(endingAt: 4.5) == [0...4.5])
        // Staying paused asks for nothing more.
        #expect(tracker.update(position: 4.5, isPlaying: false, speed: 1, now: start.addingTimeInterval(second + 1)) == nil)
    }

    @Test("Faster playback isn't taken for seeking")
    func doubleSpeed() {
        var tracker = WatchTimeTracker()
        var second: Double = 0
        _ = play(&tracker, from: 0, to: 20, startingAt: &second, speed: 2)
        #expect(tracker.takeSegments(endingAt: 20) == [0...20])
    }

    @Test("A ping carries its stretches, position, nonce and state")
    func pingRequest() throws {
        let beacon = RequestBuilder.WatchtimeBeacon(
            config: .youtube,
            trackingUrl: "https://www.youtube.com/api/stats/watchtime?ns=yt&docid=abc&plid=signed",
            xsrfToken: "xsrf",
            cfg: YouTubeYtcfg(),
            client: .web,
            auth: .guest,
            videoId: "abc",
            watchedSeconds: 65,
            durationSeconds: 300,
            playlistId: nil,
            cpn: "nonce",
            segments: [0...5, 60...65],
            mediaTime: 65,
            state: "paused",
            realTime: 12,
            isFinal: true
        )
        let request = try #require(RequestBuilder.buildWatchtimeRequest(beacon))
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        #expect(query["st"] == "0.000,60.000")
        #expect(query["et"] == "5.000,65.000")
        #expect(query["cmt"] == "65.000")
        #expect(query["cpn"] == "nonce")
        #expect(query["state"] == "paused")
        #expect(query["final"] == "1")
        #expect(query["len"] == "300.000")
        #expect(query["plid"] == "signed")
        #expect(request.httpMethod == "POST")
    }

    @Test("The playback ping can share the watchtime pings' nonce")
    func playbackPingNonce() throws {
        let request = RequestBuilder.buildPlaybackTrackingRequest(
            config: .youtube,
            trackingUrl: "https://www.youtube.com/api/stats/playback?docid=abc",
            client: .web,
            auth: .guest,
            cpn: "nonce"
        )
        let url = try #require(request?.url?.absoluteString)
        #expect(url.contains("cpn=nonce"))
    }

    @Test("A reporter needs stats URLs; it reads the video's id and length")
    func reporterFromPlayerResponse() async throws {
        let client = InnerTubeClient(config: .youtube)
        let response: [String: Any] = [
            "videoDetails": ["videoId": "abc", "lengthSeconds": "300", "isLive": false],
            "playbackTracking": [
                "videostatsPlaybackUrl": ["baseUrl": "https://s.youtube.com/api/stats/playback?docid=abc"],
                "videostatsWatchtimeUrl": ["baseUrl": "https://s.youtube.com/api/stats/watchtime?docid=abc"]
            ]
        ]
        let reporter = try #require(YouTubeWatchTimeReporter(client: client, playerResponse: response))
        #expect(reporter.videoId == "abc")

        let signedOut: [String: Any] = ["videoDetails": ["videoId": "abc"]]
        #expect(YouTubeWatchTimeReporter(client: client, playerResponse: signedOut) == nil)
    }

    @Test("Stats URLs move from the s. host to the service host")
    func canonicalHost() async {
        let client = InnerTubeClient(config: .youtube)
        let url = await client.canonicalStatsURL("https://s.youtube.com/api/stats/watchtime?docid=abc")
        #expect(url == "https://www.youtube.com/api/stats/watchtime?docid=abc")
    }
}
