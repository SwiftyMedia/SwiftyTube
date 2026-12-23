//
//  WatchedPercentParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Watch progress in feeds")
struct WatchedPercentParserTests {
    @Test("Older rows give percentDurationWatched")
    func videoRenderer() {
        let renderer = jsonNode(#"""
        { "videoId": "v1", "title": { "simpleText": "A" },
          "thumbnailOverlays": [ { "thumbnailOverlayResumePlaybackRenderer": { "percentDurationWatched": 100 } } ] }
        """#)
        #expect(YouTubeFeedParser.video(from: renderer)?.watchedPercent == 100)
    }

    @Test("Lockups give the progress bar's startPercent")
    func lockup() {
        let lockup = jsonNode(#"""
        { "contentId": "v2", "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
          "contentImage": { "thumbnailViewModel": { "overlays": [
            { "thumbnailBottomOverlayViewModel": { "progressBar": {
                "thumbnailOverlayProgressBarViewModel": { "startPercent": 42 }
            }}}
          ]}}}
        """#)
        #expect(YouTubeFeedParser.video(fromLockup: lockup)?.watchedPercent == 42)
    }

    @Test("Unstarted videos have none")
    func unstarted() {
        let renderer = jsonNode(#"{ "videoId": "v3", "title": { "simpleText": "B" } }"#)
        #expect(YouTubeFeedParser.video(from: renderer)?.watchedPercent == nil)
    }
}
