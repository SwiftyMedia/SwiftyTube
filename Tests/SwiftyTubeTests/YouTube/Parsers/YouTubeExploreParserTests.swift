//
//  YouTubeExploreParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func jsonObject(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

// Shapes from signed-out responses (Dec 2026), trimmed
@Suite("Explore pages")
struct YouTubeExploreParserTests {
    @Test("Shelves keep their order and full-list link, and skip ones of posts")
    func shelves() {
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "contents": { "sections": [
            { "richShelfRenderer": {
                "title": { "runs": [{ "text": "Live" }] },
                "endpoint": { "browseEndpoint": { "browseId": "UCEg", "params": "Egl" } },
                "contents": [{ "richItemRenderer": { "content": { "videoRenderer": {
                    "videoId": "a", "title": { "runs": [{ "text": "A" }] }, "upcomingEventData": { "startTime": "1798011000" }
                } } } }]
            } },
            { "richShelfRenderer": { "title": { "runs": [{ "text": "Latest news posts" }] }, "contents": [{ "postRenderer": {} }] } },
            { "horizontalCardListRenderer": {
                "header": { "richListHeaderRenderer": { "title": { "runs": [{ "text": "GTA VI" }, { "text": ": Featured" }] } } },
                "cards": [{ "videoCardRenderer": {
                    "videoId": "b", "title": { "runs": [{ "text": "B" }] }, "lengthText": { "simpleText": "1:31" },
                    "metadataText": { "simpleText": "91M views · 2 months ago" },
                    "bylineText": { "runs": [{ "text": "Rockstar Games", "navigationEndpoint": { "browseEndpoint": { "browseId": "UC6V" } } }] }
                } }]
            } }
        ] } }
        """#))
        #expect(page.list == nil)
        #expect(page.shelves.map(\.title) == ["Live", "GTA VI: Featured"])
        #expect(page.shelves.map(\.more) == [YouTubeBrowseTarget(browseId: "UCEg", params: "Egl"), nil])
        #expect(page.shelves.first?.videos.first?.scheduledStart == Date(timeIntervalSince1970: 1_798_011_000))
        let card = page.shelves.last?.videos.first
        #expect(card?.channelTitle == "Rockstar Games")
        #expect(card?.channelId == "UC6V")
        #expect(card?.viewCountText == "91M views")
        #expect(card?.publishedTimeText == "2 months ago")
        #expect(card?.durationSeconds == 91)
    }

    @Test("Music's mixes, games and podcast creators each fill a shelf")
    func otherKinds() {
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "contents": { "sections": [
            { "richShelfRenderer": { "title": { "runs": [{ "text": "All The Hits" }] }, "contents": [{ "richItemRenderer": { "content": {
                "lockupViewModel": {
                    "contentId": "RDCLAK5uy_a", "contentType": "LOCKUP_CONTENT_TYPE_STATION",
                    "contentImage": { "collectionThumbnailViewModel": { "primaryThumbnail": { "thumbnailViewModel": { "image": {
                        "sources": [
                            { "url": "small", "width": 180, "height": 180 },
                            { "url": "medium", "width": 640, "height": 640 },
                            { "url": "large", "width": 1200, "height": 1200 }
                        ]
                    } } } } },
                    "metadata": { "lockupMetadataViewModel": { "title": { "content": "Christmas Hits" } } }
                }
            } } }] } },
            { "horizontalCardListRenderer": {
                "header": { "richListHeaderRenderer": { "title": { "runs": [{ "text": "Top live games" }] } } },
                "cards": [{ "gameCardRenderer": { "game": { "gameDetailsRenderer": {
                    "title": { "simpleText": "Roblox" },
                    "boxArt": { "thumbnails": [{ "url": "//yt3.googleusercontent.com/box" }] },
                    "liveViewersText": { "runs": [{ "text": "50K" }, { "text": " watching worldwide" }] },
                    "endpoint": { "browseEndpoint": { "browseId": "UCO_", "params": "EgRsaXZl" } }
                } } } }]
            } },
            { "richShelfRenderer": { "title": { "runs": [{ "text": "Popular podcast creators" }] }, "contents": [{ "richItemRenderer": {
                "content": { "gridChannelRenderer": { "channelId": "UCvD", "title": { "simpleText": "A show" } } }
            } }] } }
        ] } }
        """#))
        #expect(page.shelves.map(\.title) == ["All The Hits", "Top live games", "Popular podcast creators"])
        #expect(page.shelves[0].playlists.map(\.playlistId) == ["RDCLAK5uy_a"])
        #expect(page.shelves[0].playlists.map(\.thumbnailURL) == ["medium"])
        #expect(page.shelves[1].games == [YouTubeGame(
            title: "Roblox",
            boxArtURL: "https://yt3.googleusercontent.com/box",
            viewersText: "50K watching worldwide",
            target: YouTubeBrowseTarget(browseId: "UCO_", params: "EgRsaXZl")
        )])
        #expect(page.shelves[2].channels.map(\.channelId) == ["UCvD"])
    }

    @Test("A page without shelves is one list with a next page")
    func plainList() {
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "contents": { "richGridRenderer": { "contents": [
            { "richItemRenderer": { "content": { "videoRenderer": { "videoId": "a", "title": { "runs": [{ "text": "A" }] } } } } },
            { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "next" } } } }
        ] } } }
        """#))
        #expect(page.shelves.isEmpty)
        #expect(page.list?.videos.map(\.videoId) == ["a"])
        #expect(page.continuation == "next")
    }

    @Test("A lone shelf shares its page with the loose grid below it")
    func shelfAndGrid() {
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "contents": { "richGridRenderer": { "contents": [
            { "richSectionRenderer": { "content": { "richShelfRenderer": {
                "title": { "runs": [{ "text": "Trending" }] },
                "contents": [{ "richItemRenderer": { "content": { "videoRenderer": { "videoId": "a", "title": { "runs": [{ "text": "A" }] } } } } }]
            } } } },
            { "richItemRenderer": { "content": { "videoRenderer": { "videoId": "b", "title": { "runs": [{ "text": "B" }] } } } } },
            { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "next" } } } }
        ] } } }
        """#))
        #expect(page.shelves.isEmpty)
        #expect(page.list?.title == "Trending")
        #expect(page.list?.videos.map(\.videoId) == ["a", "b"])
        #expect(page.continuation == "next")
    }

    @Test("A game's page is a list with tabs, without its About")
    func gamePage() {
        func tab(_ name: String, selected: Bool = false) -> String {
            #"""
            { "tabRenderer": { "title": "\#(name)", "selected": \#(selected), "endpoint": {
                "browseEndpoint": { "browseId": "UCO_", "params": "\#(name)" },
                "commandMetadata": { "webCommandMetadata": { "url": "/channel/UCO_/\#(name.lowercased())" } }
            } } }
            """#
        }
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [
            \#(tab("Home")),
            { "tabRenderer": { "title": "Live", "selected": true, "content": { "shelfRenderer": {
                "title": { "simpleText": "Live" },
                "content": { "gridRenderer": { "items": [{ "gridVideoRenderer": { "videoId": "a", "title": { "simpleText": "A" } } }] } }
            } } } },
            \#(tab("About"))
        ] } } }
        """#))
        #expect(page.tabs.map(\.title) == ["Home", "Live"])
        #expect(page.shelves.isEmpty)
        #expect(page.list?.videos.map(\.videoId) == ["a"])
    }

    @Test("The next part of a list")
    func continuation() {
        let page = YouTubeExploreParser.page(in: jsonObject(#"""
        { "onResponseReceivedActions": [{ "appendContinuationItemsAction": { "continuationItems": [
            { "richItemRenderer": { "content": { "videoRenderer": { "videoId": "b", "title": { "runs": [{ "text": "B" }] } } } } }
        ] } }] }
        """#))
        #expect(page.list?.videos.map(\.videoId) == ["b"])
        #expect(page.continuation == nil)
    }
}
