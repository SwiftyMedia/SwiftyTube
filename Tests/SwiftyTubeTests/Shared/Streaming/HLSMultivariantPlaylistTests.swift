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
        #expect(variants[0] == HLSVariant(bandwidth: 546_239, width: 426, height: 240, uri: "https://m/240.m3u8"))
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

    @Test("Attribute lists keep quoted values whole")
    func attributes() {
        let attrs = HLSMultivariantPlaylist.attributes(#"BANDWIDTH=1,CODECS="a,b",AUDIO="x""#[...])
        #expect(attrs == ["BANDWIDTH": "1", "CODECS": "a,b", "AUDIO": "x"])
    }
}
