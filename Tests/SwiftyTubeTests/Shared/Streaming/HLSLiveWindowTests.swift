//
//  HLSLiveWindowTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("HLS live window")
struct HLSLiveWindowTests {
    @Test("A live media playlist's segments add up to the rewind window")
    func window() throws {
        let segments = (0..<720).map { "#EXTINF:5.0,\nhttps://m/sq/\(18136 + $0)/seg.ts" }.joined(separator: "\n")
        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:5
        #EXT-X-MEDIA-SEQUENCE:18136
        #EXT-X-DATERANGE:CLASS="CUEPOINT-AD",DURATION=60.0,ID="1-AD"
        \(segments)
        """
        let window = try #require(HLSLiveWindow.parse(playlist))
        #expect(window.seconds == 3600)
        #expect(window.segmentSeconds == 5)
    }

    @Test("Uneven segments average out, and a playlist without any has no window")
    func uneven() {
        #expect(HLSLiveWindow.parse("#EXTM3U\n#EXTINF:2.0,\na\n#EXTINF:4.0,title\nb") == HLSLiveWindow(seconds: 6, segmentSeconds: 3))
        #expect(HLSLiveWindow.parse("#EXTM3U\n#EXT-X-ENDLIST") == nil)
    }
}
