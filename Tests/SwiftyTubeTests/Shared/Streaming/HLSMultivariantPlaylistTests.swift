//
//  HLSMultivariantPlaylistTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("HLS multivariant playlist")
struct HLSMultivariantPlaylistTests {
    /// Shape of a YouTube live multivariant playlist (URIs shortened).
    private let playlist = """
    #EXTM3U
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:URI="https://m/audio233.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
    #EXT-X-STREAM-INF:BANDWIDTH=546239,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,FRAME-RATE=30,AUDIO="233"
    https://m/240.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=1209862,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,FRAME-RATE=30,AUDIO="234"
    https://m/360.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=1568726,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=854x480,FRAME-RATE=30,AUDIO="234"
    https://m/480.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=2969452,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,FRAME-RATE=30,AUDIO="234"
    https://m/720.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=290288,CODECS="avc1.42C00B,mp4a.40.5",RESOLUTION=256x144,FRAME-RATE=15,AUDIO="233"
    https://m/144.m3u8
    """

    @Test("Parses variants, including quoted commas in CODECS")
    func variants() {
        let variants = HLSMultivariantPlaylist.variants(in: playlist)
        #expect(variants.count == 5)
        #expect(variants[0] == HLSVariant(bandwidth: 546_239, width: 426, height: 240, codec: .h264, uri: "https://m/240.m3u8"))
        #expect(variants.map(\.height) == [240, 360, 480, 720, 144])
    }

    @Test("Picks the best variant that fits the quality cap")
    func selection() {
        let variants = HLSMultivariantPlaylist.variants(in: playlist)
        #expect(HLSMultivariantPlaylist.variant(for: .p480, in: variants)?.height == 480)
        #expect(HLSMultivariantPlaylist.variant(for: .p1080, in: variants)?.height == 720)
        #expect(HLSMultivariantPlaylist.variant(for: .auto, in: variants)?.bandwidth == 2_969_452)
        // Nothing fits 100p-ish caps: fall back to the smallest variant.
        let large = variants.filter { ($0.height ?? 0) >= 360 }
        #expect(HLSMultivariantPlaylist.variant(for: .p240, in: large)?.height == 360)
    }

    /// Shape of an ordinary video's playlist: VP9 and HDR copies beside the H.264 ones
    @Test("VP9 is used only above 1080p, and HDR never")
    func mixedCodecs() {
        let variants = HLSMultivariantPlaylist.variants(in: """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=6321284,CODECS="avc1.64002A,mp4a.40.2",RESOLUTION=1920x1080,VIDEO-RANGE=SDR
        a
        #EXT-X-STREAM-INF:BANDWIDTH=7689974,CODECS="vp09.00.41.08,mp4a.40.2",RESOLUTION=1920x1080,VIDEO-RANGE=SDR
        b
        #EXT-X-STREAM-INF:BANDWIDTH=28033687,CODECS="vp09.00.51.08,mp4a.40.2",RESOLUTION=3840x2160,VIDEO-RANGE=SDR
        c
        #EXT-X-STREAM-INF:BANDWIDTH=32574395,CODECS="vp09.02.51.10.01.09.16.09.00,mp4a.40.2",RESOLUTION=3840x2160,VIDEO-RANGE=PQ
        d
        """)
        #expect(HLSMultivariantPlaylist.variant(for: .p1080, in: variants, tallCodecs: [.vp9])?.uri == "a")
        #expect(HLSMultivariantPlaylist.variant(for: .p2160, in: variants, tallCodecs: [.vp9])?.uri == "c")
        #expect(HLSMultivariantPlaylist.variant(for: .p2160, in: variants)?.uri == "a")
    }

    @Test("Audio-only playback takes the rendition the best variant uses, made absolute")
    func bestAudioRendition() throws {
        let live = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:URI="https://m/audio233.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
        #EXT-X-MEDIA:URI="audio234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=507418,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,AUDIO="233"
        https://m/240.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4561186,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="234"
        https://m/1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=269034,CODECS="avc1.42C00B,mp4a.40.5",RESOLUTION=256x144,AUDIO="233"
        https://m/144.m3u8
        """
        let base = try #require(URL(string: "https://m/api/master.m3u8"))
        let rendition = HLSMultivariantPlaylist.bestAudioRendition(in: live, baseURL: base)
        #expect(rendition == HLSAudioRendition(uri: "https://m/api/audio234.m3u8", codec: "mp4a.40.2"))
        // Muxed variants without audio renditions leave nothing to pick
        let muxed = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,CODECS=\"avc1,mp4a.40.2\"\nhttps://m/a.m3u8\n"
        #expect(HLSMultivariantPlaylist.bestAudioRendition(in: muxed, baseURL: base) == nil)
    }

    @Test("Attribute lists keep quoted values whole")
    func attributes() {
        let attrs = HLSMultivariantPlaylist.attributes(#"BANDWIDTH=1,CODECS="a,b",AUDIO="x""#[...])
        #expect(attrs == ["BANDWIDTH": "1", "CODECS": "a,b", "AUDIO": "x"])
    }

    @Test("Cuts the playlist to one variant and its audio, with absolute URIs")
    func singleVariant() throws {
        let multivariant = """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:URI="audio233.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
        #EXT-X-MEDIA:URI="audio234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=546239,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,AUDIO="233"
        240.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1209862,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,AUDIO="234"
        https://other/360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2969452,CODECS="avc1.4D401F,mp4a.40.2",RESOLUTION=1280x720,AUDIO="234"
        720.m3u8
        """
        let base = try #require(URL(string: "https://m/hls/master.m3u8"))

        let trimmed = HLSMultivariantPlaylist.singleVariant(of: multivariant, baseURL: base, bandwidth: 1_209_862)
        #expect(trimmed == """
        #EXTM3U
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MEDIA:URI="https://m/hls/audio234.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=1209862,CODECS="avc1.4D401E,mp4a.40.2",RESOLUTION=640x360,AUDIO="234"
        https://other/360.m3u8

        """)
        #expect(HLSMultivariantPlaylist.variants(in: trimmed ?? "").map(\.height) == [360])

        // No bandwidth plays the best; one under every variant plays the smallest
        let best = HLSMultivariantPlaylist.singleVariant(of: multivariant, baseURL: base, bandwidth: nil) ?? ""
        #expect(HLSMultivariantPlaylist.variants(in: best).map(\.uri) == ["https://m/hls/720.m3u8"])
        let smallest = HLSMultivariantPlaylist.singleVariant(of: multivariant, baseURL: base, bandwidth: 1) ?? ""
        #expect(HLSMultivariantPlaylist.variants(in: smallest).map(\.height) == [240])
        #expect(smallest.contains("audio233.m3u8") && !smallest.contains("audio234.m3u8"))
        // Between two variants, the one under the rate
        let under = HLSMultivariantPlaylist.singleVariant(of: multivariant, baseURL: base, bandwidth: 2_000_000) ?? ""
        #expect(HLSMultivariantPlaylist.variants(in: under).map(\.height) == [360])

        #expect(HLSMultivariantPlaylist.singleVariant(of: "#EXTM3U\n", baseURL: base, bandwidth: nil) == nil)
    }
}
