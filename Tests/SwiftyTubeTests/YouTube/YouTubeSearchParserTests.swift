//
//  YouTubeSearchParserTests.swift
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

@Suite("YouTube search")
struct YouTubeSearchParserTests {
    @Test("one option encodes to the same params as its single filter")
    func singleOptions() {
        #expect(YouTubeSearchOptions().params == nil)
        for type in YouTubeSearchFilter.allCases {
            #expect(YouTubeSearchOptions(type: type).params == type.rawValue)
        }
        for date in YouTubeSearchUploadDate.allCases {
            #expect(YouTubeSearchOptions(uploadDate: date).params == date.rawValue)
        }
        for duration in YouTubeSearchDuration.allCases {
            #expect(YouTubeSearchOptions(duration: duration).params == duration.rawValue)
        }
        for sort in YouTubeSearchSortOrder.allCases where sort != .relevance {
            #expect(YouTubeSearchOptions(sort: sort).params == sort.rawValue)
        }
    }

    @Test("options combine into one params, and can turn off spelling correction")
    func combinedOptions() {
        let options = YouTubeSearchOptions(type: .video, uploadDate: .thisWeek, duration: .long, sort: .uploadDate)
        #expect(options.params == "CAISBggDEAEYAg==")
        #expect(!options.isDefault)
        // The params of YouTube's own "Search instead for" link.
        #expect(YouTubeSearchOptions(correctsSpelling: false).params == "QgIIAQ==")
        #expect(YouTubeSearchOptions(correctsSpelling: false).isDefault)
    }

    @Test("results keep YouTube's order: channel, shelves, Shorts grid, videos, playlists")
    func mixedItems() {
        let json = jsonObject(#"""
        { "contents": { "twoColumnSearchResultsRenderer": { "primaryContents": { "sectionListRenderer": { "contents": [
          { "itemSectionRenderer": { "contents": [
            { "channelRenderer": {
                "channelId": "UCbeast", "title": { "simpleText": "MrBeast" },
                "thumbnail": { "thumbnails": [ { "url": "//yt3.ggpht.com/a=s176", "width": 176, "height": 176 } ] },
                "subscriberCountText": { "simpleText": "@MrBeast" },
                "videoCountText": { "simpleText": "529M subscribers" } } },
            { "shelfRenderer": {
                "title": { "simpleText": "Latest from MrBeast" },
                "content": { "verticalListRenderer": { "items": [
                  { "videoRenderer": { "videoId": "l1", "title": { "runs": [ { "text": "Latest 1" } ] } } },
                  { "videoRenderer": { "videoId": "l2", "title": { "runs": [ { "text": "Latest 2" } ] } } }
                ] } } } },
            { "gridShelfViewModel": {
                "header": { "sectionHeaderViewModel": { "headline": { "content": "Shorts" } } },
                "contents": [ { "shortsLockupViewModel": {
                  "onTap": { "innertubeCommand": { "reelWatchEndpoint": { "videoId": "s1" } } },
                  "overlayMetadata": { "primaryText": { "content": "A short" } } } } ] } },
            { "shelfRenderer": {
                "title": { "simpleText": "Latest posts from MrBeast" },
                "content": { "horizontalListRenderer": { "items": [ { "postRenderer": { "postId": "p" } } ] } } } },
            { "videoRenderer": { "videoId": "v1", "title": { "runs": [ { "text": "Yacht" } ] } } },
            { "lockupViewModel": {
                "contentId": "PL1", "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
                "metadata": { "lockupMetadataViewModel": { "title": { "content": "Best of" } } } } }
          ] } },
          { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "NEXT" } } } }
        ] } } } } }
        """#)
        let results = YouTubeFeedParser.searchResults(in: json)
        #expect(results.items.count == 5)
        #expect(results.continuation == "NEXT")

        guard results.items.count == 5 else { return }
        guard case .channel(let channel) = results.items[0] else {
            Issue.record("expected a channel first")
            return
        }
        #expect(channel.handle == "MrBeast")
        #expect(channel.subscriberCountText == "529M subscribers")
        #expect(channel.videoCountText == nil)
        #expect(channel.thumbnailURL == "https://yt3.ggpht.com/a=s176")

        if case .shelf(let shelf) = results.items[1] {
            #expect(shelf.title == "Latest from MrBeast")
            #expect(shelf.videos.map(\.videoId) == ["l1", "l2"])
        } else {
            Issue.record("expected the Latest shelf second")
        }
        if case .shelf(let shorts) = results.items[2] {
            #expect(shorts.title == "Shorts")
            #expect(shorts.videos.first?.isShort == true)
        } else {
            Issue.record("expected the Shorts grid third")
        }
        if case .video(let video) = results.items[3] {
            #expect(video.videoId == "v1")
        } else {
            Issue.record("expected a video fourth")
        }
        if case .playlist(let playlist) = results.items[4] {
            #expect(playlist.playlistId == "PL1")
        } else {
            Issue.record("expected a playlist last")
        }
    }

    @Test("continuation pages read the appended item section")
    func continuationItems() {
        let json = jsonObject(#"""
        { "onResponseReceivedCommands": [ { "appendContinuationItemsAction": { "continuationItems": [
            { "itemSectionRenderer": { "contents": [
              { "videoRenderer": { "videoId": "c1", "title": { "runs": [ { "text": "One" } ] } } },
              { "videoRenderer": { "videoId": "c2", "title": { "runs": [ { "text": "Two" } ] } } }
            ] } },
            { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "MORE" } } } }
        ] } } ] }
        """#)
        let results = YouTubeFeedParser.searchResults(in: json)
        let ids: [String] = results.items.compactMap {
            if case .video(let video) = $0 { return video.videoId }
            return nil
        }
        #expect(ids == ["c1", "c2"])
        #expect(results.continuation == "MORE")
    }

    @Test("a corrected search names both queries")
    func showingResultsFor() {
        let json = jsonObject(#"""
        { "contents": { "twoColumnSearchResultsRenderer": { "primaryContents": { "sectionListRenderer": { "contents": [
          { "itemSectionRenderer": { "contents": [
            { "showingResultsForRenderer": {
                "showingResultsFor": { "runs": [ { "text": "Showing results for" } ] },
                "correctedQuery": { "runs": [ { "text": "how to " }, { "text": "cook", "italics": true } ] },
                "correctedQueryEndpoint": { "searchEndpoint": { "query": "how to cook pasta" } },
                "originalQuery": { "simpleText": "how to cok pasta" },
                "originalQueryEndpoint": { "searchEndpoint": { "query": "how to cok pasta", "params": "QgIIAQ%3D%3D" } } } },
            { "videoRenderer": { "videoId": "v1", "title": { "runs": [ { "text": "Pasta" } ] } } }
          ] } }
        ] } } } } }
        """#)
        let results = YouTubeFeedParser.searchResults(in: json)
        #expect(results.correction == YouTubeSearchCorrection(
            kind: .showingResultsFor, correctedQuery: "how to cook pasta", originalQuery: "how to cok pasta"
        ))
        #expect(results.correctedQuery == "how to cok pasta")
        #expect(results.items.count == 1)
    }

    @Test("a suggested correction keeps the results for the typed query")
    func didYouMean() {
        let json = jsonObject(#"""
        { "contents": { "itemSectionRenderer": { "contents": [
            { "didYouMeanRenderer": {
                "didYouMean": { "runs": [ { "text": "Did you mean: " } ] },
                "correctedQuery": { "runs": [ { "text": "linus tech tips" } ] },
                "correctedQueryEndpoint": { "searchEndpoint": { "query": "linus tech tips" } } } }
        ] } } }
        """#)
        let correction = YouTubeFeedParser.searchResults(in: json).correction
        #expect(correction?.kind == .didYouMean)
        #expect(correction?.correctedQuery == "linus tech tips")
        #expect(correction?.originalQuery == nil)
    }
}
