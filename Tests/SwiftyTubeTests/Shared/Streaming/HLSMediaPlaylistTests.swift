//
//  HLSMediaPlaylistTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("HLS media playlist")
struct HLSMediaPlaylistTests {
    /// Shape of a YouTube live media playlist with 1 s segments (URIs shortened)
    private let text = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-TARGETDURATION:1
    #EXT-X-MEDIA-SEQUENCE:820
    #EXT-X-PROGRAM-DATE-TIME:2026-12-12T14:34:30.671+00:00
    #EXTINF:1.0,
    https://g/sq/820/seg.ts
    #EXTINF:1.0,
    https://g/sq/821/seg.ts
    #EXTINF:1.0,
    https://g/sq/822/seg.ts
    #EXT-X-DISCONTINUITY
    #EXTINF:2.0,
    seg/823.ts
    #EXTINF:1.0,
    https://g/sq/824/seg.ts
    """
    private let base = URL(string: "https://g/playlist/index.m3u8")!

    @Test("Numbers segments from the media sequence and keeps their own tags")
    func parses() throws {
        let playlist = try #require(HLSMediaPlaylist(text, baseURL: base))
        #expect(playlist.header == ["#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:1"])
        #expect(playlist.segments.map(\.sequence) == [820, 821, 822, 823, 824])
        #expect(playlist.segments[0].tags == ["#EXT-X-PROGRAM-DATE-TIME:2026-12-12T14:34:30.671+00:00", "#EXTINF:1.0,"])
        #expect(playlist.segments[3].tags == ["#EXT-X-DISCONTINUITY", "#EXTINF:2.0,"])
        #expect(playlist.segments[3].uri == "https://g/playlist/seg/823.ts")
        #expect(playlist.targetDuration == 1)
        #expect(!playlist.hasEnded)
        #expect(playlist.window == HLSLiveWindow(seconds: 6, segmentSeconds: 1.2))
        #expect(HLSMediaPlaylist("#EXTM3U\n#EXT-X-ENDLIST\n", baseURL: base) == nil)
    }

    @Test("Starts a time behind the newest segment, three segments at least")
    func behindLive() throws {
        let playlist = try #require(HLSMediaPlaylist(text, baseURL: base))
        #expect(playlist.sequence(behindLive: 0) == 822)
        #expect(playlist.sequence(behindLive: 3.5) == 821)
        #expect(playlist.sequence(behindLive: 100) == 820)
    }

    @Test("Writes a window of the playlist with new segment URIs")
    func window() throws {
        let playlist = try #require(HLSMediaPlaylist(text + "\n#EXT-X-ENDLIST", baseURL: base))
        #expect(playlist.text(from: 823) { "/s/\($0.sequence).ts" } == """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:1
        #EXT-X-MEDIA-SEQUENCE:823
        #EXT-X-DISCONTINUITY
        #EXTINF:2.0,
        /s/823.ts
        #EXTINF:1.0,
        /s/824.ts
        #EXT-X-ENDLIST

        """)
    }
}
