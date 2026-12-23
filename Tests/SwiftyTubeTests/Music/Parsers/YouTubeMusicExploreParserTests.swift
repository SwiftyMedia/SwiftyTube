//
//  YouTubeMusicExploreParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func exploreJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

/// A browse response whose section list holds `sections`
private func explorePage(_ sections: String) -> [String: Any] {
    exploreJSON(#"""
    { "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": {
      "sectionListRenderer": { "contents": [\#(sections)] }
    } } }] } } }
    """#)
}

private let albumCard = #"""
{ "musicTwoRowItemRenderer": {
  "title": { "runs": [{ "text": "New Album" }] },
  "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_new",
    "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ALBUM" } } } }
} }
"""#

private let songRow = #"""
{ "musicResponsiveListItemRenderer": { "videoId": "c1", "flexColumns": [
  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Chart Song" }] } } }
] } }
"""#

@Suite("YouTube Music explore parser")
struct YouTubeMusicExploreParserTests {
    @Test("Moods carousel yields mood tiles with category params")
    func moods() {
        let sections = YouTubeMusicExploreParser.sections(in: .converted(explorePage(#"""
        { "musicCarouselShelfRenderer": {
          "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{
            "text": "Moods & genres",
            "navigationEndpoint": { "browseEndpoint": { "browseId": "FEmusic_moods_and_genres" } }
          }] } } },
          "contents": [
            { "musicNavigationButtonRenderer": {
              "buttonText": { "runs": [{ "text": "Chill" }] },
              "clickCommand": { "browseEndpoint": { "browseId": "FEmusic_moods_and_genres_category", "params": "chill" } }
            } },
            { "musicTwoRowItemRenderer": {
              "title": { "runs": [{ "text": "Focus" }] },
              "navigationEndpoint": { "browseEndpoint": { "browseId": "FEmusic_other", "params": "ignored" } }
            } },
            { "musicNavigationButtonRenderer": {} }
          ]
        } }
        """#)))
        #expect(sections == [YouTubeMusicExploreSection(
            title: "Moods & genres",
            kind: .moods,
            moods: [YouTubeMusicMood(title: "Chill", params: "chill"), YouTubeMusicMood(title: "Focus", params: nil)]
        )])
    }

    @Test("Carousels render as cards unless chart, video or song-only shelves")
    func carouselKinds() {
        let sections = YouTubeMusicExploreParser.sections(in: .converted(explorePage(#"""
        { "musicCarouselShelfRenderer": {
          "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{ "text": "New albums" }] } } },
          "contents": [\#(albumCard)]
        } },
        { "musicCarouselShelfRenderer": {
          "header": { "musicCarouselShelfBasicHeaderRenderer": {
            "title": { "runs": [{ "text": "Top charts" }] },
            "moreContentButton": { "buttonRenderer": { "navigationEndpoint": { "browseEndpoint": { "browseId": "VLPLcharts" } } } }
          } },
          "contents": [\#(albumCard)]
        } },
        { "musicCarouselShelfRenderer": {
          "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{ "text": "Trending" }] } } },
          "contents": [\#(songRow)]
        } },
        { "musicCarouselShelfRenderer": {
          "header": { "musicCarouselShelfBasicHeaderRenderer": { "title": { "runs": [{ "text": "Dropped" }] } } },
          "contents": [{ "musicTwoRowItemRenderer": { "title": { "runs": [{ "text": "No endpoint" }] } } }]
        } }
        """#)))
        #expect(sections.map(\.title) == ["New albums", "Top charts", "Trending"])
        #expect(sections.map(\.kind) == [.cards, .rows, .rows])
    }

    @Test("Shelf, immersive and grid sections get their fixed titles")
    func otherShelves() {
        let sections = YouTubeMusicExploreParser.sections(in: .converted(explorePage(#"""
        { "musicShelfRenderer": { "contents": [\#(songRow)] } },
        { "musicShelfRenderer": {
          "header": { "musicShelfHeaderRenderer": { "title": { "runs": [{ "text": "Top songs" }] } } },
          "contents": [\#(songRow)]
        } },
        { "musicImmersiveCarouselShelfRenderer": { "contents": [\#(albumCard)] } },
        { "gridRenderer": { "items": [\#(albumCard)] } },
        { "gridRenderer": { "items": [] } }
        """#)))
        #expect(sections.map(\.title) == ["Songs", "Top songs", "Featured", "More"])
        #expect(sections.map(\.kind) == [.rows, .rows, .cards, .cards])
    }

    @Test("Responses without a section list yield no sections")
    func missingSectionList() {
        #expect(YouTubeMusicExploreParser.sections(in: .empty).isEmpty)
    }

    @Test("Shelf rows nested in its contents renderer keep the section")
    func nestedShelfRows() {
        let sections = YouTubeMusicExploreParser.sections(in: .converted(explorePage(#"""
        { "musicShelfRenderer": {
          "title": { "runs": [{ "text": "Trending" }] },
          "content": { "musicShelfContentsRenderer": { "contents": [\#(songRow)] } }
        } }
        """#)))
        #expect(sections.map(\.title) == ["Trending"])
        #expect(sections.first?.items.count == 1)
    }
}
