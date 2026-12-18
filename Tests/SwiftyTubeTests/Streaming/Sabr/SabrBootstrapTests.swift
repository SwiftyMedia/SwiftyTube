//
//  SabrBootstrapTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR bootstrap and index")
struct SabrBootstrapTests {
    /// A trimmed WEB_REMIX `/player` answer: formats carry no `url` or `signatureCipher`
    private static let fixtureJSON = """
    {
      "responseContext": {"visitorData": "CgtWaXNpdG9yMTIz"},
      "playabilityStatus": {"status": "OK"},
      "streamingData": {
        "expiresInSeconds": "21540",
        "serverAbrStreamingUrl": "https://rr3---sn-abc.googlevideo.com/videoplayback?expire=1&sabr=1&n=aBcD&rqh=1",
        "adaptiveFormats": [
          {"itag": 160, "mimeType": "video/mp4; codecs=\\"avc1.4d400c\\"", "bitrate": 90000, "width": 256, "height": 144,
           "lastModified": "1700000000000002", "contentLength": "1000000", "approxDurationMs": "212000"},
          {"itag": 278, "mimeType": "video/webm; codecs=\\"vp9\\"", "bitrate": 80000, "width": 256, "height": 144,
           "contentLength": "900000", "approxDurationMs": "212000"},
          {"itag": 140, "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "bitrate": 130000, "audioQuality": "AUDIO_QUALITY_MEDIUM",
           "audioChannels": 2, "lastModified": "1700000000000001", "contentLength": "3433000", "approxDurationMs": "212045"},
          {"itag": 251, "mimeType": "audio/webm; codecs=\\"opus\\"", "bitrate": 150000, "audioQuality": "AUDIO_QUALITY_MEDIUM",
           "audioChannels": 2, "lastModified": "1700000000000003", "xtags": "CggKA2xhbmcSAWVu", "contentLength": "3700000",
           "approxDurationMs": "212041", "loudnessDb": -4.25},
          {"itag": 251, "mimeType": "audio/webm; codecs=\\"opus\\"", "bitrate": 150000, "audioQuality": "AUDIO_QUALITY_MEDIUM",
           "audioChannels": 2, "lastModified": "1700000000000004", "isDrc": true, "contentLength": "3700000", "approxDurationMs": "212041"},
          {"itag": 251, "mimeType": "audio/webm; codecs=\\"opus\\"", "bitrate": 150000, "audioQuality": "AUDIO_QUALITY_HIGH",
           "audioChannels": 2, "contentLength": "3700000", "approxDurationMs": "212041"}
        ]
      },
      "playerConfig": {
        "mediaCommonConfig": {"mediaUstreamerRequestConfig": {"videoPlaybackUstreamerConfig": "CAESBHRlc3QaAggB-_8"}}
      },
      "videoDetails": {"videoId": "kJQP7kiw5Fk", "lengthSeconds": "212"}
    }
    """

    private static func fixture() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(fixtureJSON.utf8)) as? [String: Any])
    }

    @Test("Picks the best playable audio format with a SABR identity and reads what the session needs")
    func extraction() throws {
        let bootstrap = try #require(SabrBootstrap.from(playerResponse: try Self.fixture(), client: .webRemix, poToken: "AQID-_8"))
        // Opus over AAC; never the DRC copy, nor the format without lastModified
        #expect(bootstrap.audioFormat.itag == 251)
        #expect(bootstrap.audioFormat.lastModified == 1_700_000_000_000_003)
        #expect(bootstrap.audioFormat.xtags == "CggKA2xhbmcSAWVu")
        #expect(bootstrap.audioFormat.contentLength == 3_700_000)
        #expect(bootstrap.audioFormat.approxDurationMs == 212_041)
        #expect(bootstrap.audioFormat.container == "webm")
        #expect(bootstrap.audioFormat.loudnessDb == -4.25)
        #expect(!bootstrap.audioFormat.isDrc)
        #expect(bootstrap.durationMs == 212_041)
        #expect(bootstrap.videoId == "kJQP7kiw5Fk")
        #expect(bootstrap.clientId == 67)
        #expect(bootstrap.clientName == "WEB_REMIX")
        #expect(bootstrap.clientVersion == YouTubeClient.webRemix.clientVersion)
        #expect(bootstrap.origin == "https://music.youtube.com")
        #expect(bootstrap.visitorData == "CgtWaXNpdG9yMTIz")
        #expect(bootstrap.expiresInSeconds == 21540)
        #expect(bootstrap.poToken == Data([1, 2, 3, 0xFB, 0xFF]))
        #expect(bootstrap.ustreamerConfig == Data([0x08, 0x01, 0x12, 0x04, 0x74, 0x65, 0x73, 0x74, 0x1A, 0x02, 0x08, 0x01, 0xFB, 0xFF]))
        // The 144p video with a last-modified time is the one reported as buffered
        #expect(bootstrap.discardVideo?.formatId.itag == 160)
        #expect(bootstrap.discardVideo?.height == 144)
        #expect(bootstrap.needsNTransform)
        #expect(!bootstrap.description.contains("googlevideo"))
    }

    @Test("Preferences reach the format choice")
    func preferences() throws {
        let high = try #require(SabrBootstrap.from(playerResponse: try Self.fixture(), client: .webRemix, audioQuality: .high))
        // HIGH has no lastModified, so the best remaining format wins
        #expect(high.audioFormat.itag == 251)
        #expect(high.audioFormat.lastModified == 1_700_000_000_000_003)
    }

    @Test("No SABR URL, no ustreamer config, or a URL off googlevideo gives nil")
    func rejections() throws {
        var noURL = try Self.fixture()
        var streaming = try #require(noURL["streamingData"] as? [String: Any])
        streaming.removeValue(forKey: "serverAbrStreamingUrl")
        noURL["streamingData"] = streaming
        #expect(SabrBootstrap.from(playerResponse: noURL, client: .webRemix) == nil)

        var noConfig = try Self.fixture()
        noConfig.removeValue(forKey: "playerConfig")
        #expect(SabrBootstrap.from(playerResponse: noConfig, client: .webRemix) == nil)

        var offsite = try Self.fixture()
        streaming = try #require(offsite["streamingData"] as? [String: Any])
        streaming["serverAbrStreamingUrl"] = "https://evil.example.com/videoplayback?sabr=1"
        offsite["streamingData"] = streaming
        #expect(SabrBootstrap.from(playerResponse: offsite, client: .webRemix) == nil)

        #expect(SabrBootstrap.from(playerResponse: [:], client: .webRemix) == nil)
    }

    @Test("Only HTTPS googlevideo /videoplayback URLs are accepted as streaming or redirect targets")
    func urlValidation() throws {
        let bootstrap = try #require(SabrBootstrap.from(playerResponse: try Self.fixture(), client: .webRemix))
        #expect(bootstrap.withStreamingURL("https://rr1---sn-x.googlevideo.com/videoplayback?n=1")?.serverAbrStreamingUrl != nil)
        #expect(bootstrap.withStreamingURL("https://rr1---sn-x.googlevideo.com/videoplayback?sabr=1")?.needsNTransform == false)
        for bad in [
            "http://rr1---sn-x.googlevideo.com/videoplayback",
            "https://googlevideo.com.evil.test/videoplayback",
            "https://rr1---sn-x.googlevideo.com:8443/videoplayback",
            "https://rr1---sn-x.googlevideo.com/elsewhere",
            "https://user:pass@rr1---sn-x.googlevideo.com/videoplayback"
        ] {
            #expect(bootstrap.withStreamingURL(bad) == nil, "\(bad)")
        }
    }

    @Test("An MP4 sidx gives every segment's byte offset and start time")
    func sidxIndex() throws {
        let file = SabrTestFile(container: "mp4")
        let index = try #require(SabrSegmentIndex.parse(initSegment: Data(file.initData), container: "mp4"))
        #expect(index.entries.map(\.byteStart) == file.segments.map(\.start))
        #expect(index.entries.map(\.startMs) == file.segments.map(\.startMs))
        #expect(index.endByte == file.totalLength)
        #expect(index.entryIndex(containing: file.segments[2].start + 10) == 2)
        #expect(index.entryIndex(containing: file.segments[0].start - 1) == nil)
        #expect(SabrSegmentIndex.parse(initSegment: Data(file.initData.prefix(40)), container: "mp4") == nil)
    }

    @Test("WebM Cues give every cluster's byte offset and start time")
    func cuesIndex() throws {
        let file = SabrTestFile(container: "webm")
        let index = try #require(SabrSegmentIndex.parse(initSegment: Data(file.initData), container: "webm"))
        #expect(index.entries.map(\.byteStart) == file.segments.map(\.start))
        #expect(index.entries.map(\.startMs) == file.segments.map(\.startMs))
        #expect(index.endByte == nil)
        #expect(SabrSegmentIndex.parse(initSegment: Data([0x1A, 0x45]), container: "webm") == nil)
    }
}
