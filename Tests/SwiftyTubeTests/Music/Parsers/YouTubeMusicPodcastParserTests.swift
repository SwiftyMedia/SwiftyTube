//
//  YouTubeMusicPodcastParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func podcastJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

private let multiRowEpisode = #"""
{ "musicMultiRowListItemRenderer": {
  "onTap": { "watchEndpoint": { "videoId": "ep1" } },
  "title": { "runs": [{ "text": "Pilot" }] },
  "description": { "runs": [{ "text": "Where it starts" }] },
  "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "ep-small" }, { "url": "ep-large" }] } } },
  "subtitle": { "runs": [{ "text": "17K views" }, { "text": " • " }, { "text": "4 hr ago" }, { "text": " • " }, { "text": "1 hr 23 mins" }] }
} }
"""#

@Suite("YouTube Music podcast parser")
struct YouTubeMusicPodcastParserTests {
    @Test("Show page reads the immersive and responsive headers and secondary episodes")
    func showPage() {
        let json = podcastJSON(#"""
        {
          "header": { "musicImmersiveHeaderRenderer": {
            "title": { "runs": [{ "text": "The Show" }] },
            "description": { "musicDescriptionShelfRenderer": { "description": { "runs": [{ "text": "Full blurb" }] } } },
            "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "show-art" }] } } }
          } },
          "contents": { "twoColumnBrowseResultsRenderer": {
            "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
              { "musicResponsiveHeaderRenderer": {
                "title": { "runs": [{ "text": "The Show" }] },
                "straplineTextOne": { "runs": [{ "text": "Host Network" }] },
                "buttons": [{ "subscribeButtonRenderer": { "subscribed": true } }]
              } }
            ] } } } }],
            "secondaryContents": { "sectionListRenderer": { "contents": [
              { "musicShelfRenderer": { "contents": [\#(multiRowEpisode)] } }
            ] } }
          } }
        }
        """#)
        let page = YouTubeMusicPodcastParser.page(in: .converted(json))
        #expect(page.title == "The Show")
        #expect(page.author == "Host Network")
        #expect(page.descriptionText == "Full blurb")
        #expect(page.thumbnailUrl == "show-art")
        #expect(page.isSubscribed)
        #expect(page.episodes == [YouTubeMusicEpisode(
            videoId: "ep1",
            title: "Pilot",
            duration: 4980,
            thumbnailUrl: "ep-large",
            publishDate: "4 hr ago",
            descriptionText: "Where it starts",
            viewsText: "17K views"
        )])
    }

    @Test("Single-column page takes episodes from item sections and the microformat blurb")
    func singleColumnPage() {
        let json = podcastJSON(#"""
        {
          "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": {
            "contents": [{ "itemSectionRenderer": { "contents": [
              { "musicPlaylistShelfRenderer": { "contents": [
                { "musicMultiRowListItemRenderer": {
                  "onTap": { "watchEndpoint": { "videoId": "ep2" } },
                  "title": { "runs": [{ "text": "Second" }] },
                  "playbackProgress": { "musicPlaybackProgressRenderer": { "durationText": { "runs": [{ "text": "52:10" }] } } },
                  "subtitle": { "runs": [{ "text": "Mar 3, 2026" }, { "text": " • " }, { "text": "1 hr" }] }
                } },
                { "musicMultiRowListItemRenderer": { "title": { "runs": [{ "text": "No video" }] } } }
              ] } }
            ] } }]
          } } } }] } },
          "microformat": { "microformatDataRenderer": { "description": "From the microformat" } }
        }
        """#)
        let page = YouTubeMusicPodcastParser.page(in: .converted(json))
        #expect(page.title == nil)
        #expect(page.descriptionText == "From the microformat")
        #expect(page.episodes.map(\.videoId) == ["ep2"])
        #expect(page.episodes.first?.duration == 3130)
        #expect(page.episodes.first?.publishDate == "Mar 3, 2026")
    }

    @Test("A spoken length is never a publish date, even when the progress bar has the length")
    func spokenLengthBeforeDate() {
        let json = podcastJSON(#"""
        { "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": {
          "contents": [{ "musicShelfRenderer": { "contents": [
            { "musicMultiRowListItemRenderer": {
              "onTap": { "watchEndpoint": { "videoId": "ep3" } },
              "title": { "runs": [{ "text": "Third" }] },
              "playbackProgress": { "musicPlaybackProgressRenderer": { "durationText": { "runs": [{ "text": "52:10" }] } } },
              "subtitle": { "runs": [{ "text": "1 hr" }, { "text": " • " }, { "text": "Mar 3, 2026" }] }
            } }
          ] } }]
        } } } }] } } }
        """#)
        let episode = YouTubeMusicPodcastParser.page(in: .converted(json)).episodes.first
        #expect(episode?.duration == 3130)
        #expect(episode?.publishDate == "Mar 3, 2026")
    }

    @Test("Music shelf rows nested in its contents renderer are read")
    func nestedMusicShelf() {
        let json = podcastJSON(#"""
        { "contents": { "twoColumnBrowseResultsRenderer": {
          "secondaryContents": { "sectionListRenderer": { "contents": [
            { "musicShelfRenderer": { "content": { "musicShelfContentsRenderer": { "contents": [
              \#(multiRowEpisode),
              { "musicResponsiveListItemRenderer": {
                "videoId": "ep4",
                "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "row-art" }] } } },
                "flexColumns": [{ "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Row Episode" }] } } }]
              } }
            ] } } } }
          ] } }
        } } }
        """#)
        let episodes = YouTubeMusicPodcastParser.episodes(in: .converted(json))
        #expect(episodes.map(\.videoId) == ["ep1", "ep4"])
        #expect(episodes.last?.title == "Row Episode")
        #expect(episodes.last?.thumbnailUrl == "row-art")
    }

    @Test("Toggled subscribe button and subtitle author with blurb")
    func subtitleHeader() {
        let json = podcastJSON(#"""
        { "header": { "musicDetailHeaderRenderer": {
          "title": { "runs": [{ "text": "Talk" }] },
          "subtitle": { "runs": [{ "text": "Podcaster" }, { "text": " • " }, { "text": "Weekly conversations" }] },
          "buttons": [{ "toggleButtonRenderer": { "isToggled": true } }]
        } } }
        """#)
        let page = YouTubeMusicPodcastParser.page(in: .converted(json))
        #expect(page.title == "Talk")
        #expect(page.author == "Podcaster")
        #expect(page.descriptionText == "Weekly conversations")
        #expect(page.isSubscribed)
        #expect(page.episodes.isEmpty)
    }

    @Test("The author repeated in the subtitle leaves room for the real blurb")
    func repeatedAuthor() {
        let json = podcastJSON(#"""
        { "header": { "musicDetailHeaderRenderer": {
          "title": { "runs": [{ "text": "Talk" }] },
          "straplineTextOne": { "runs": [{ "text": "Host Network" }] },
          "subtitle": { "runs": [{ "text": "Host Network" }] }
        } },
          "microformat": { "microformatDataRenderer": { "description": "Weekly conversations about history" } } }
        """#)
        let page = YouTubeMusicPodcastParser.page(in: .converted(json))
        #expect(page.author == "Host Network")
        #expect(page.descriptionText == "Weekly conversations about history")
    }

    @Test("The next page token comes from the episode shelf, old or new shape")
    func continuation() {
        let old = podcastJSON(#"""
        { "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
          { "musicShelfRenderer": { "contents": [], "continuations": [{ "nextContinuationData": { "continuation": "old-token" } }] } }
        ] } } } }] } } }
        """#)
        #expect(YouTubeMusicPodcastParser.page(in: .converted(old)).continuation == "old-token")

        let new = podcastJSON(#"""
        { "contents": { "twoColumnBrowseResultsRenderer": { "secondaryContents": { "sectionListRenderer": { "contents": [
          { "musicShelfRenderer": { "contents": [
            { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "new-token" } } } }
          ] } }
        ] } } } } }
        """#)
        #expect(YouTubeMusicPodcastParser.page(in: .converted(new)).continuation == "new-token")
        #expect(YouTubeMusicPodcastParser.page(in: .empty).continuation == nil)
    }
}
