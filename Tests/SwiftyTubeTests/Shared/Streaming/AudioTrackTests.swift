//
//  AudioTrackTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func decodeFormat(_ json: String) -> Format {
    // swiftlint:disable:next force_try
    try! JSONDecoder().decode(Format.self, from: Data(json.utf8))
}

// One audio format per track, shaped like the iOS client's answer for a dubbed video
private func audioFormat(
    id: String,
    name: String,
    isDefault: Bool,
    xtags: String,
    bitrate: Int = 130_000,
    drc: Bool = false
) -> Format {
    decodeFormat("""
    {"itag":251,"url":"https://rr1---sn-x.googlevideo.com/videoplayback?itag=251","mimeType":"audio/webm; codecs=\\"opus\\"",
    "bitrate":\(bitrate),"audioQuality":"AUDIO_QUALITY_MEDIUM","audioChannels":2,
    "audioTrack":{"id":"\(id)","displayName":"\(name)","audioIsDefault":\(isDefault)},
    "xtags":"\(xtags)"\(drc ? #","isDrc":true"# : "")}
    """)
}

private enum Tags {
    static let original = "ChEKBWFjb250EghvcmlnaW5hbAoKCgRsYW5nEgJlbg"
    static let originalDrc = "ChEKBWFjb250EghvcmlnaW5hbAoICgNkcmMSATEKCgoEbGFuZxICZW4"
    static let dubbedSpanish = "Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICZXM"
    static let autoDubbedSpanish = "ChQKBWFjb250EgtkdWJiZWQtYXV0bwoKCgRsYW5nEgJlcw"
}

@Suite("Audio tracks")
struct AudioTrackTests {
    private let spanish = audioFormat(
        id: "es.3", name: "Spanish", isDefault: false, xtags: Tags.dubbedSpanish, bitrate: 160_000
    )
    private let original = audioFormat(
        id: "en.4", name: "English original", isDefault: true, xtags: Tags.original
    )
    private let originalDrc = audioFormat(
        id: "en.4", name: "English original", isDefault: true, xtags: Tags.originalDrc, bitrate: 170_000, drc: true
    )

    @Test("xtags decode from the player response and from stream URLs")
    func tags() {
        #expect(XTags.decode(Tags.originalDrc) == ["acont": "original", "drc": "1", "lang": "en"])
        #expect(XTags.decode("not base64!") == nil)
        let fromURL = decodeFormat(
            #"{"itag":140,"url":"https://x.googlevideo.com/videoplayback?xtags=acont%3Ddubbed-auto%3Alang%3Dde","audioTrack":{"id":"de.3"}}"#
        )
        #expect(fromURL.tags == ["acont": "dubbed-auto", "lang": "de"])
        #expect(fromURL.track?.kind == .autoDubbed)
    }

    @Test("The original wins over a louder dub and over its Stable volume copy")
    func prefersOriginal() {
        let formats = [spanish, originalDrc, original]
        let picked = FormatSelector.bestAudioFormat(from: formats)
        #expect(picked?.audioTrack?.id == "en.4")
        #expect(picked?.isDrc != true)
    }

    @Test("A chosen language plays when the video has it, else the original")
    func language() {
        let formats = [original, spanish]
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .language("es"))?.audioTrack?.id == "es.3")
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .language("fr"))?.audioTrack?.id == "en.4")
    }

    @Test("A chosen track plays by id, else the original")
    func trackById() {
        let formats = [original, spanish]
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .track("es.3"))?.audioTrack?.id == "es.3")
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .track("de.3"))?.audioTrack?.id == "en.4")
    }

    @Test("The track list reads from a raw player response")
    func tracksFromPlayerJSON() throws {
        let json = """
        {"streamingData":{"adaptiveFormats":[
        {"itag":251,"url":"https://x/a","mimeType":"audio/webm; codecs=\\"opus\\"",
        "audioTrack":{"id":"es.3","displayName":"Spanish"},"xtags":"\(Tags.dubbedSpanish)"},
        {"itag":140,"url":"https://x/b","mimeType":"audio/mp4","audioTrack":{"id":"en.4","displayName":"English original"},"xtags":"\(Tags.original)"},
        {"itag":137,"url":"https://x/c","mimeType":"video/mp4"}]}}
        """
        let player = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(FormatSelector.audioTracks(inPlayer: player).map(\.id) == ["en.4", "es.3"])
        #expect(FormatSelector.audioTracks(inPlayer: [:]).isEmpty)
    }

    @Test("YouTube's default follows audioIsDefault, even when it's a dub")
    func youtubeDefault() {
        let defaultDub = audioFormat(id: "es.3", name: "Spanish", isDefault: true, xtags: Tags.autoDubbedSpanish)
        let plainOriginal = audioFormat(id: "en.4", name: "English original", isDefault: false, xtags: Tags.original)
        let formats = [plainOriginal, defaultDub]
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .youtubeDefault)?.audioTrack?.id == "es.3")
        #expect(FormatSelector.bestAudioFormat(from: formats, track: .original)?.audioTrack?.id == "en.4")
    }

    @Test("The track list puts the original first and reads each kind")
    func trackList() {
        let tracks = FormatSelector.audioTracks(in: [spanish, original, originalDrc])
        #expect(tracks.map(\.id) == ["en.4", "es.3"])
        #expect(tracks.map(\.kind) == [.original, .dubbed])
        #expect(tracks.first?.languageCode == "en")
    }

    @Test("Single-language videos pass through untouched")
    func singleLanguage() {
        let plain = decodeFormat(
            #"{"itag":251,"url":"https://x/a","mimeType":"audio/webm; codecs=\"opus\"","audioQuality":"AUDIO_QUALITY_MEDIUM"}"#
        )
        #expect(FormatSelector.audioTracks(in: [plain]).isEmpty)
        #expect(FormatSelector.formats([plain], for: .language("es")).count == 1)
    }

    @Test("Language codes match by prefix, not across scripts")
    func matching() {
        #expect(AudioTrack(id: "en-US.4").matches(language: "en"))
        #expect(AudioTrack(id: "zh-Hans.3").matches(language: "zh-Hans"))
        #expect(!AudioTrack(id: "zh-Hant.3").matches(language: "zh-Hans"))
        #expect(AudioTrack(id: "pt.3", displayName: "Portuguese").isOriginal == false)
        #expect(AudioTrack(id: "fr.4").isOriginal)
    }
}
