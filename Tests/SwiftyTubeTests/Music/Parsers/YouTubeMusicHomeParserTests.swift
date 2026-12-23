//
//  YouTubeMusicHomeParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func homeJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

/// A carousel holding one watch-only song card
private let songCarousel = #"""
{ "musicCarouselShelfRenderer": {
  "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{ "text": "Quick picks" }] } } },
  "contents": [{ "musicTwoRowItemRenderer": {
    "title": { "runs": [{ "text": "Tune" }] },
    "navigationEndpoint": { "watchEndpoint": { "videoId": "h1" } }
  } }]
} }
"""#

@Suite("YouTube Music home parser")
struct YouTubeMusicHomeParserTests {
    @Test("First page yields chips, titled sections and the continuation")
    func firstPage() throws {
        let json = homeJSON(#"""
        { "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": {
          "header": { "chipCloudRenderer": { "chips": [
            { "chipCloudChipRenderer": {
              "text": { "runs": [{ "text": "Relax" }] },
              "navigationEndpoint": { "browseEndpoint": { "browseId": "FEmusic_home", "params": "relax-params" } }
            } },
            { "chipCloudChipRenderer": { "text": { "runs": [{ "text": "Podcasts" }] } } }
          ] } },
          "contents": [
            \#(songCarousel),
            { "musicCarouselShelfRenderer": {
              "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{ "text": "Empty" }] } } },
              "contents": [{ "musicTwoRowItemRenderer": { "title": { "runs": [{ "text": "No endpoint" }] } } }]
            } },
            { "musicCarouselShelfRenderer": { "contents": [] } },
            { "musicTastebuilderShelfRenderer": {} }
          ],
          "continuations": [{ "nextContinuationData": { "continuation": "next-token" } }]
        } } } }] } } }
        """#)
        let page = try #require(YouTubeMusicHomeParser.page(in: .converted(json)))
        #expect(page.chips == [
            YouTubeMusicChip(title: "Relax", params: "relax-params"),
            YouTubeMusicChip(title: "Podcasts", params: nil)
        ])
        #expect(page.sections.map(\.title) == ["Quick picks"])
        #expect(page.sections.first?.items == [.song(YouTubeMusicSong(videoId: "h1", title: "Tune"))])
        #expect(page.continuation == "next-token")
    }

    @Test("Continuation page yields sections without chips")
    func continuationPage() throws {
        let json = homeJSON(#"""
        { "continuationContents": { "sectionListContinuation": {
          "contents": [\#(songCarousel)]
        } } }
        """#)
        let page = try #require(YouTubeMusicHomeParser.continuation(in: .converted(json)))
        #expect(page.chips.isEmpty)
        #expect(page.sections.map(\.title) == ["Quick picks"])
        #expect(page.continuation == nil)
    }

    @Test("Responses without a section list yield nil")
    func missingSectionList() {
        #expect(YouTubeMusicHomeParser.page(in: .converted(["contents": [String: Any]()])) == nil)
        #expect(YouTubeMusicHomeParser.continuation(in: .converted(["contents": [String: Any]()])) == nil)
    }
}
