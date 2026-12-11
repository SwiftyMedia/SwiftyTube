//
//  WatchedPercentParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func jsonObject(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

@Suite("Watch progress in feeds")
struct WatchedPercentParserTests {
    @Test("Older rows give percentDurationWatched")
    func videoRenderer() {
        let renderer = jsonObject(#"""
        { "videoId": "v1", "title": { "simpleText": "A" },
          "thumbnailOverlays": [ { "thumbnailOverlayResumePlaybackRenderer": { "percentDurationWatched": 100 } } ] }
        """#)
        #expect(YouTubeFeedParser.video(from: renderer, rendererKey: "videoRenderer")?.watchedPercent == 100)
    }

    @Test("Lockups give the progress bar's startPercent")
    func lockup() {
        let lockup = jsonObject(#"""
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
        let renderer = jsonObject(#"{ "videoId": "v3", "title": { "simpleText": "B" } }"#)
        #expect(YouTubeFeedParser.video(from: renderer, rendererKey: "videoRenderer")?.watchedPercent == nil)
    }
}
