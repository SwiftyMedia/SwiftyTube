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

    /// The fixture with its `adaptiveFormats` changed by `change`
    private static func fixture(formats change: (inout [Any]) throws -> Void) throws -> [String: Any] {
        var response = try fixture()
        var streaming = try #require(response["streamingData"] as? [String: Any])
        var formats = try #require(streaming["adaptiveFormats"] as? [Any])
        try change(&formats)
        streaming["adaptiveFormats"] = formats
        response["streamingData"] = streaming
        return response
    }

    private static func format(_ json: String) throws -> Format {
        try JSONDecoder().decode(Format.self, from: Data(json.utf8))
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

    @Test("A length past Int64 milliseconds counts as absent: approxDurationMs still serves, and with neither there is no bootstrap")
    func lengthOverflow() throws {
        var huge = try Self.fixture()
        huge["videoDetails"] = ["videoId": "kJQP7kiw5Fk", "lengthSeconds": "9223372036854776"]
        #expect(SabrBootstrap.from(playerResponse: huge, client: .webRemix)?.durationMs == 212_041)

        let stripped: (inout [Any]) throws -> Void = { formats in
            formats = formats.map { ($0 as? [String: Any])?.filter { $0.key != "approxDurationMs" } ?? $0 }
        }
        var lengthOnly = try Self.fixture(formats: stripped)
        #expect(SabrBootstrap.from(playerResponse: lengthOnly, client: .webRemix)?.durationMs == 212_000)
        lengthOnly["videoDetails"] = huge["videoDetails"]
        #expect(SabrBootstrap.from(playerResponse: lengthOnly, client: .webRemix) == nil)
    }

    @Test("A null or malformed format entry drops only itself")
    func malformedFormatEntries() throws {
        let response = try Self.fixture { formats in
            formats.insert(NSNull(), at: 0)
            formats.insert("format", at: 2)
            formats.append(["itag": "not a number", "mimeType": 5])
        }
        let bootstrap = try #require(SabrBootstrap.from(playerResponse: response, client: .webRemix))
        #expect(bootstrap.audioFormat.itag == 251)
        #expect(bootstrap.discardVideo?.formatId.itag == 160)
    }

    @Test("The discarded video format needs a positive itag; without one there is none")
    func discardNeedsItag() throws {
        let smaller: [String: Any] = [
            "mimeType": "video/mp4; codecs=\"avc1.4d400b\"", "bitrate": 30000, "width": 160, "height": 90,
            "lastModified": "1700000000000009", "contentLength": "400000", "approxDurationMs": "212000"
        ]
        var zero = smaller
        zero["itag"] = 0
        let withItagless = try Self.fixture { $0 += [smaller, zero] }
        let bootstrap = try #require(SabrBootstrap.from(playerResponse: withItagless, client: .webRemix))
        #expect(bootstrap.discardVideo?.formatId.itag == 160)
        #expect(bootstrap.discardVideo?.height == 144)

        let onlyItagless = try Self.fixture { formats in
            formats = formats.compactMap { $0 as? [String: Any] }.filter { $0["width"] == nil } + [smaller, zero]
        }
        let none = try #require(SabrBootstrap.from(playerResponse: onlyItagless, client: .webRemix))
        #expect(none.discardVideo == nil)
    }

    @Test("A content length of zero or less counts as unknown")
    func nonPositiveContentLength() throws {
        for (value, expected) in [("0", nil), ("-5", nil), ("12", Int64(12)), ("x", nil)] as [(String, Int64?)] {
            let bootstrap = try #require(SabrBootstrap.from(playerResponse: SabrFixture.playerResponse(contentLength: value), client: .webRemix))
            #expect(bootstrap.audioFormat.contentLength == expected, "\(value)")
        }
    }

    @Test("A hostile channel count neither traps nor wins; real counts rank as before")
    func channelCounts() throws {
        let hostile = try Self.fixture { formats in
            formats = formats.map { entry in
                guard var format = entry as? [String: Any], format["itag"] as? Int == 140 else { return entry }
                format["audioChannels"] = Int.max
                return format
            }
        }
        #expect(SabrBootstrap.from(playerResponse: hostile, client: .webRemix)?.audioFormat.itag == 251)

        func audio(_ itag: Int, channels: String) throws -> Format {
            try Self.format(#"{"itag": \#(itag), "audioQuality": "AUDIO_QUALITY_MEDIUM", "audioChannels": \#(channels), "bitrate": 128000}"#)
        }
        let stereo = try audio(1, channels: "2")
        let surround = try audio(2, channels: "6")
        let huge = try audio(3, channels: "9223372036854775807")
        let negative = try audio(4, channels: "-9223372036854775808")
        #expect(FormatSelector.formatScore(surround) > FormatSelector.formatScore(stereo))
        #expect(FormatSelector.formatScore(huge) == FormatSelector.formatScore(stereo))
        #expect(FormatSelector.formatScore(negative) == FormatSelector.formatScore(stereo))
        #expect(FormatSelector.bestAudioFormat(from: [stereo, huge, negative, surround])?.itag == 2)
    }

    @Test("A preferred format wins when it is still there with a SABR identity, matching language and Stable volume")
    func preferredFormat() throws {
        let response = try Self.fixture()
        func pick(_ json: String) throws -> SabrBootstrap.AudioFormat? {
            SabrBootstrap.from(playerResponse: response, client: .webRemix, preferredFormat: try Self.format(json))?.audioFormat
        }
        #expect(try pick(#"{"itag": 140}"#)?.itag == 140)
        #expect(try pick(#"{"itag": 251, "isDrc": true}"#)?.lastModified == 1_700_000_000_000_004)
        #expect(try pick(#"{"itag": 251}"#)?.lastModified == 1_700_000_000_000_003)
        // Not in the response, or another language: the usual choice
        #expect(try pick(#"{"itag": 18}"#)?.itag == 251)
        #expect(try pick(#"{"itag": 140, "audioTrack": {"id": "de.4", "displayName": "German"}}"#)?.itag == 251)
        // A video format is never SABR's audio
        #expect(try pick(#"{"itag": 160, "width": 256, "height": 144}"#)?.itag == 251)
    }

    @Test("An audio MIME type with a line break or other control character is never a candidate")
    func mimeWithControlCharacters() throws {
        for injected in ["audio/webm\r\nX-Injected: 1; codecs=\"opus\"", "audio/webm\n; codecs=\"opus\"", "audio/webm\u{0}; codecs=\"opus\""] {
            let opusInjected = try Self.fixture { formats in
                formats = formats.map { entry in
                    guard var format = entry as? [String: Any], format["itag"] as? Int == 251 else { return entry }
                    format["mimeType"] = injected
                    return format
                }
            }
            // Every Opus copy is out, so AAC is chosen
            let bootstrap = try #require(SabrBootstrap.from(playerResponse: opusInjected, client: .webRemix))
            #expect(bootstrap.audioFormat.itag == 140)
            #expect(SabrBootstrap.isPlainHeaderValue(bootstrap.audioFormat.mimeType))
            // Even when asked for by itag
            let preferred = try Self.format(#"{"itag": 251}"#)
            #expect(SabrBootstrap.from(playerResponse: opusInjected, client: .webRemix, preferredFormat: preferred)?.audioFormat.itag == 140)

            let onlyInjected = try Self.fixture { formats in
                formats = formats.compactMap { $0 as? [String: Any] }.filter { $0["itag"] as? Int != 140 }.map { format in
                    var format = format
                    if format["itag"] as? Int == 251 { format["mimeType"] = injected }
                    return format
                }
            }
            #expect(SabrBootstrap.from(playerResponse: onlyInjected, client: .webRemix) == nil)
        }
        #expect(SabrBootstrap.isPlainHeaderValue("audio/mp4; codecs=\"mp4a.40.2\""))
        #expect(!SabrBootstrap.isPlainHeaderValue("audio/webm\u{7F}"))
        #expect(!SabrBootstrap.isPlainHeaderValue("audio/webm\t"))
        #expect(!SabrBootstrap.isPlainHeaderValue("audio/wébm"))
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

    // MARK: - Hostile indexes

    private static func be32(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }

    private static func be64(_ value: UInt64) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian, Array.init)
    }

    private static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        be32(UInt32(8 + payload.count)) + Array(type.utf8) + payload
    }

    /// A version 1 sidx: timescale 1000, the given first offset, one reference per size
    private static func sidx(firstOffset: UInt64, sizes: [UInt32], count: Int? = nil) -> [UInt8] {
        var payload: [UInt8] = [1, 0, 0, 0] + be32(1) + be32(1000) + be64(0) + be64(firstOffset) + [0, 0]
        payload += [UInt8((count ?? sizes.count) >> 8), UInt8((count ?? sizes.count) & 0xFF)]
        for size in sizes {
            payload += be32(size) + be32(5000) + be32(0x9000_0000)
        }
        return box("sidx", payload)
    }

    @Test("MP4 box sizes past the input, or below their own header, end the walk without trapping")
    func hostileBoxSizes() {
        let ftyp = Self.box("ftyp", Array("dash".utf8) + Self.be32(0))
        let huge = ftyp + Self.be32(1) + Array("free".utf8) + Self.be64(.max) + [UInt8](repeating: 0, count: 16)
        #expect(SabrSegmentIndex.parseSidx(huge) == nil)
        let past = ftyp + Self.be32(.max) + Array("free".utf8) + [UInt8](repeating: 0, count: 16)
        #expect(SabrSegmentIndex.parseSidx(past) == nil)
        let underHeader = ftyp + Self.be32(1) + Array("free".utf8) + Self.be64(8) + Self.sidx(firstOffset: 0, sizes: [100])
        #expect(SabrSegmentIndex.parseSidx(underHeader) == nil)

        // The same sidx after a valid large-size box still parses
        let large = ftyp + Self.be32(1) + Array("free".utf8) + Self.be64(24) + [UInt8](repeating: 0, count: 8)
        let index = SabrSegmentIndex.parseSidx(large + Self.sidx(firstOffset: 0, sizes: [100, 200]))
        let sidxEnd = Int64(large.count + Self.sidx(firstOffset: 0, sizes: [100, 200]).count)
        #expect(index?.entries.map(\.byteStart) == [sidxEnd, sidxEnd + 100])
        #expect(index?.endByte == sidxEnd + 300)
    }

    @Test("sidx references are read only from inside the sidx box")
    func sidxStaysInsideItsBox() {
        // Claims three references but holds one; the box after it would supply two more
        let short = Self.sidx(firstOffset: 0, sizes: [100], count: 3)
        let after = Self.box("free", [UInt8](repeating: 0, count: 16))
        #expect(SabrSegmentIndex.parseSidx(short + after) == nil)
    }

    @Test("sidx offsets that do not fit in Int64 give no index")
    func sidxOffsetOverflow() {
        #expect(SabrSegmentIndex.parseSidx(Self.sidx(firstOffset: .max, sizes: [100])) == nil)
        #expect(SabrSegmentIndex.parseSidx(Self.sidx(firstOffset: UInt64(Int64.max), sizes: [100])) == nil)
        // The first offset fits, the running total does not
        let sizes: [UInt32] = [0x7FFF_FFFF, 1]
        let nearEnd = UInt64(Int64.max) - UInt64(Self.sidx(firstOffset: 0, sizes: sizes).count) - 10
        #expect(SabrSegmentIndex.parseSidx(Self.sidx(firstOffset: nearEnd, sizes: sizes)) == nil)
        let fits = Self.sidx(firstOffset: nearEnd, sizes: [5])
        #expect(SabrSegmentIndex.parseSidx(fits)?.endByte == Int64(fits.count) + Int64(nearEnd) + 5)
    }

    /// EBML element with an 8-byte size
    private static func element(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] {
        [UInt8](id) + [0x01] + Self.be64(UInt64(payload.count)).dropFirst() + payload
    }

    @Test("WebM cues whose offset does not fit are skipped and the rest kept")
    func hostileCuePositions() throws {
        let ebml = Self.element([0x1A, 0x45, 0xDF, 0xA3], Self.element([0x42, 0x82], Array("webm".utf8)))
        let segmentHead: [UInt8] = [0x18, 0x53, 0x80, 0x67, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
        func cue(time: UInt32, position: UInt64) -> [UInt8] {
            let positions = Self.element([0xF7], [1]) + Self.element([0xF1], Self.be64(position))
            return Self.element([0xBB], Self.element([0xB3], Self.be32(time)) + Self.element([0xB7], positions))
        }
        let cues = Self.element(
            [0x1C, 0x53, 0xBB, 0x6B],
            cue(time: 0, position: .max) + cue(time: 5000, position: 100) + cue(time: 10000, position: UInt64(Int64.max))
        )
        let index = try #require(SabrSegmentIndex.parseCues(ebml + segmentHead + cues))
        let segmentStart = Int64(ebml.count + segmentHead.count)
        #expect(index.entries == [SabrSegmentIndex.Entry(byteStart: segmentStart + 100, startMs: 5000)])
    }
}
