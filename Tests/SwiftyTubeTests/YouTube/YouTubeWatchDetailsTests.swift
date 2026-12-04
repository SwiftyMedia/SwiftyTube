//
//  YouTubeWatchDetailsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func jsonObject(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

@Suite("YouTube watch details")
struct YouTubeWatchDetailsTests {
    // "🎉" is two UTF-16 units, so the link offsets below only line up when
    // they're treated as UTF-16 (as YouTube sends them), not as characters.
    private let nextJSON = jsonObject(#"""
    {
      "contents": { "twoColumnWatchNextResults": { "results": { "results": { "contents": [
        { "videoPrimaryInfoRenderer": {
            "title": { "runs": [{ "text": "Title" }] },
            "superTitleLink": { "runs": [{ "text": "#swift" }, { "text": " " }, { "text": "#ios" }] },
            "dateText": { "simpleText": "Oct 9, 2014" },
            "relativeDateText": { "simpleText": "12 years ago" }
        } },
        { "videoSecondaryInfoRenderer": {
            "owner": { "videoOwnerRenderer": {
                "title": { "runs": [{ "text": "Owner" }] },
                "subscriberCountText": { "simpleText": "285K subscribers" }
            } },
            "attributedDescription": {
              "content": "🎉 Hi\n1:05 Part two\nSee example.com/lo...",
              "commandRuns": [
                { "startIndex": 6, "length": 4, "onTap": { "innertubeCommand": {
                    "watchEndpoint": { "videoId": "cur", "startTimeSeconds": 65 } } } },
                { "startIndex": 24, "length": 17, "onTap": { "innertubeCommand": {
                    "urlEndpoint": { "url": "https://www.youtube.com/redirect?event=video_description&q=https%3A%2F%2Fexample.com%2Flong%2Fpath&v=cur" } } } },
                { "startIndex": 40, "length": 10, "onTap": { "innertubeCommand": {
                    "urlEndpoint": { "url": "https://out.of/range" } } } }
              ]
            }
        } }
      ] } } } }
    }
    """#)

    @Test("details parse description, links, dates, subscribers and hashtags")
    func details() throws {
        let details = try #require(YouTubeWatchParser.details(in: nextJSON))
        #expect(details.description == "🎉 Hi\n1:05 Part two\nSee example.com/lo...")
        #expect(details.dateText == "Oct 9, 2014")
        #expect(details.relativeDateText == "12 years ago")
        #expect(details.subscriberCountText == "285K subscribers")
        #expect(details.hashtags == ["#swift", "#ios"])

        // The out-of-range run is dropped.
        #expect(details.descriptionLinks.count == 2)
        let timestamp = details.descriptionLinks[0]
        #expect(timestamp.target == .video(videoId: "cur", startSeconds: 65))
        let timestampRange = try #require(timestamp.range(in: details.description))
        #expect(details.description[timestampRange] == "1:05")

        let link = details.descriptionLinks[1]
        #expect(link.target == .url("https://example.com/long/path"))
        let linkRange = try #require(link.range(in: details.description))
        #expect(details.description[linkRange] == "example.com/lo...")
    }

    @Test("watch() carries the details")
    func watchCarriesDetails() {
        let watch = YouTubeWatchParser.watch(in: nextJSON, videoId: "cur")
        #expect(watch.details?.subscriberCountText == "285K subscribers")
    }

    @Test("legacy description runs and the panel publish date are used as fallbacks")
    func legacyFallbacks() throws {
        let json = jsonObject(#"""
        {
          "videoSecondaryInfoRenderer": {
            "description": { "runs": [
              { "text": "By " },
              { "text": "@owner", "navigationEndpoint": {
                  "browseEndpoint": { "browseId": "UCowner", "params": "P" } } },
              { "text": " today" }
            ] }
          },
          "engagementPanels": [
            { "videoDescriptionHeaderRenderer": { "publishDate": { "simpleText": "Jan 2, 2020" } } }
          ]
        }
        """#)
        let details = try #require(YouTubeWatchParser.details(in: json))
        #expect(details.description == "By @owner today")
        #expect(details.dateText == "Jan 2, 2020")
        let mention = try #require(details.descriptionLinks.first)
        #expect(mention.target == .browse(browseId: "UCowner", params: "P"))
        let range = try #require(mention.range(in: details.description))
        #expect(details.description[range] == "@owner")
    }

    @Test("panel description is used when the secondary renderer has none")
    func panelDescription() throws {
        let json = jsonObject(#"""
        { "expandableVideoDescriptionBodyRenderer": {
            "attributedDescriptionBodyText": { "content": "From the panel" } } }
        """#)
        let details = try #require(YouTubeWatchParser.details(in: json))
        #expect(details.description == "From the panel")
        #expect(details.descriptionLinks.isEmpty)
    }

    @Test("details are nil when the response has none")
    func noDetails() {
        let json = jsonObject(#"{ "contents": {} }"#)
        #expect(YouTubeWatchParser.details(in: json) == nil)
    }

    @Test("redirect wrapper is removed and relative paths made absolute")
    func unwrapRedirect() {
        #expect(YouTubeWatchParser.unwrapRedirect(
            "https://www.youtube.com/redirect?event=x&q=https%3A%2F%2Fa.b%2Fc"
        ) == "https://a.b/c")
        #expect(YouTubeWatchParser.unwrapRedirect("/hashtag/swift") == "https://www.youtube.com/hashtag/swift")
        #expect(YouTubeWatchParser.unwrapRedirect("https://a.b/redirect?q=x") == "https://a.b/redirect?q=x")
    }
}
