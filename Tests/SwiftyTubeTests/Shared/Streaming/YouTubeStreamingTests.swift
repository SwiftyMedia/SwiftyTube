//
//  YouTubeStreamingTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func format(_ json: String) -> Format {
    // swiftlint:disable:next force_try
    try! JSONDecoder().decode(Format.self, from: Data(json.utf8))
}

@Suite("YouTube streaming")
struct YouTubeStreamingTests {
    private let muxed360 = format(
        #"{"itag":18,"mimeType":"video/mp4; codecs=\"avc1.42001E\"","width":640,"height":360,"audioChannels":2,"url":"https://example/360"}"#
    )
    private let muxed720 = format(
        #"{"itag":22,"mimeType":"video/mp4; codecs=\"avc1.64001F\"","width":1280,"height":720,"audioChannels":2,"url":"https://example/720"}"#
    )
    private let muxed1080 = format(
        #"{"itag":37,"mimeType":"video/mp4; codecs=\"avc1.640028\"","width":1920,"height":1080,"audioChannels":2,"url":"https://example/1080"}"#
    )

    @Test("VideoQuality maps to heights")
    func qualityHeights() {
        #expect(VideoQuality.auto.height == nil)
        #expect(VideoQuality.p1080.height == 1080)
        #expect(VideoQuality.p360.height == 360)
    }

    @Test("Height preference caps to the nearest stream at or below")
    func heightCap() {
        let all = [muxed360, muxed720, muxed1080]
        #expect(FormatSelector.bestVideoFormat(from: all, preference: .auto)?.itag == 37)
        #expect(FormatSelector.bestVideoFormat(from: all, preference: .p1080)?.itag == 37)
        #expect(FormatSelector.bestVideoFormat(from: all, preference: .p720)?.itag == 22)
        #expect(FormatSelector.bestVideoFormat(from: all, preference: .p480)?.itag == 18)
    }

    @Test("Height preference above the ceiling picks the smallest stream")
    func heightAboveCeiling() {
        let all = [muxed360, muxed720]
        #expect(FormatSelector.bestVideoFormat(from: all, preference: .p2160)?.itag == 22)
    }

    @Test("SELECT BY HEIGHT handles empty pools")
    func emptyPool() {
        #expect(FormatSelector.selectByHeight([], preference: .p720) { _ in 0 } == nil)
        #expect(FormatSelector.selectByHeight([], preference: .p720, by: FormatSelector.videoOnlyCappedOrder) == nil)
    }

    // MARK: Video-only (split) selection

    private let video480 = format(
        #"{"itag":135,"mimeType":"video/mp4; codecs=\"avc1.4d401e\"","width":854,"height":480,"bitrate":1000000,"url":"https://example/135"}"#
    )
    private let video720 = format(
        #"{"itag":136,"mimeType":"video/mp4; codecs=\"avc1.4d401f\"","width":1280,"height":720,"bitrate":2000000,"url":"https://example/136"}"#
    )
    /// Same height as `video720`, higher bitrate, AV1 in MP4 (so it passes the H.264/MP4 pool).
    private let av1720 = format(
        #"{"itag":398,"mimeType":"video/mp4; codecs=\"av01.0.05M.08\"","width":1280,"height":720,"bitrate":2500000,"url":"https://example/398"}"#
    )
    private let vp9720 = format(
        #"{"itag":247,"mimeType":"video/webm; codecs=\"vp9\"","width":1280,"height":720,"bitrate":1800000,"url":"https://example/247"}"#
    )
    private let video1080 = format(
        #"{"itag":137,"mimeType":"video/mp4; codecs=\"avc1.640028\"","width":1920,"height":1080,"bitrate":4000000,"url":"https://example/137"}"#
    )
    private let video1080p60 = format(
        #"{"itag":299,"mimeType":"video/mp4; codecs=\"avc1.64002a\"","width":1920,"height":1080,"bitrate":6000000,"url":"https://example/299"}"#
    )

    @Test("Video-only cap picks the tallest stream at or below the requested height")
    func videoOnlyCapRespected() {
        let all = [video1080p60, video1080, video720, video480]
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p720)?.itag == 136)
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p480)?.itag == 135)
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p1080)?.itag == 299)
        // A cap between two heights takes the one below.
        #expect(FormatSelector.bestVideoOnlyFormat(from: [video1080, video480], preference: .p720)?.itag == 135)
        // A cap above the tallest stream takes the tallest.
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p2160)?.itag == 299)
    }

    @Test("Video-only cap prefers avc1 over a higher-bitrate stream of equal height")
    func videoOnlyCapPrefersH264() {
        #expect(FormatSelector.bestVideoOnlyFormat(from: [av1720, video720], preference: .p720)?.itag == 136)
        #expect(FormatSelector.bestVideoOnlyFormat(from: [video720, av1720], preference: .p720)?.itag == 136)
        // With no avc1 at that height, the other MP4 stream still beats a shorter avc1.
        #expect(FormatSelector.bestVideoOnlyFormat(from: [av1720, video480], preference: .p720)?.itag == 398)
        // WebM stays out while any H.264/MP4 stream exists, even if it is taller than the cap.
        #expect(FormatSelector.bestVideoOnlyFormat(from: [vp9720, video1080], preference: .p720)?.itag == 137)
    }

    @Test("Video-only cap falls back to the smallest stream when none fits")
    func videoOnlyCapFallback() {
        let all = [video1080p60, video1080, video720, av1720]
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p480)?.itag == 136)
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .p240)?.itag == 136)
        #expect(FormatSelector.bestVideoOnlyFormat(from: [video1080p60, video1080], preference: .p360)?.itag == 299)
    }

    @Test("Video-only with no cap keeps the highest resolution")
    func videoOnlyNoCap() {
        let all = [video480, video720, video1080, video1080p60]
        #expect(FormatSelector.bestVideoOnlyFormat(from: all)?.itag == 299)
        #expect(FormatSelector.bestVideoOnlyFormat(from: all, preference: .auto)?.itag == 299)
        #expect(FormatSelector.bestVideoOnlyFormat(from: [], preference: .p720) == nil)
    }

    @Test("YouTube chain ends in the WEB client")
    func youtubeChain() {
        let chain = ClientFallbackChain.youtube
        #expect(chain.last?.client == .web)
        #expect(chain.count == ClientFallbackChain.preferred.count)
    }

    @Test("PlaybackResult carries muxed dimensions through Codable")
    func muxedDimensionsCodable() throws {
        let result = PlaybackResult(
            streamUrl: "u", itag: 22, mimeType: "m", bitrate: 2,
            audioQuality: "q", videoId: "v", title: nil, author: nil,
            duration: nil, expiresInSeconds: 1, clientName: "WEB",
            musicVideoType: nil, hasVideoContent: true,
            muxedStreamUrl: "mu", muxedWidth: 1280, muxedHeight: 720, loudnessDb: nil
        )
        let decoded = try JSONDecoder().decode(PlaybackResult.self, from: try JSONEncoder().encode(result))
        #expect(decoded.muxedWidth == 1280)
        #expect(decoded.muxedHeight == 720)
        #expect(decoded == result)
    }
}
