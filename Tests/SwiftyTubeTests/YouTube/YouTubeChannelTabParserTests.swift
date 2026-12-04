//
//  YouTubeChannelTabParserTests.swift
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

@Suite("YouTube channel tabs")
struct YouTubeChannelTabParserTests {
    @Test("tab kind comes from the web path, whatever the title's language")
    func tabKinds() {
        let json = jsonObject(#"""
        { "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [
          { "tabRenderer": { "title": "Übersicht", "selected": true, "endpoint": {
              "commandMetadata": { "webCommandMetadata": { "url": "/@Rick/featured" } },
              "browseEndpoint": { "browseId": "UCx", "params": "HOME" } } } },
          { "tabRenderer": { "title": "Videos", "endpoint": {
              "commandMetadata": { "webCommandMetadata": { "url": "/@Rick/videos" } },
              "browseEndpoint": { "browseId": "UCx", "params": "VIDEOS" } } } },
          { "tabRenderer": { "title": "Live", "endpoint": {
              "commandMetadata": { "webCommandMetadata": { "url": "/@Rick/streams" } },
              "browseEndpoint": { "browseId": "UCx", "params": "LIVE" } } } },
          { "tabRenderer": { "title": "Veröffentlichungen", "endpoint": {
              "commandMetadata": { "webCommandMetadata": { "url": "/@Rick/releases" } },
              "browseEndpoint": { "browseId": "UCx", "params": "REL" } } } },
          { "tabRenderer": { "title": "Shop", "endpoint": {
              "commandMetadata": { "webCommandMetadata": { "url": "/@Rick/store" } },
              "browseEndpoint": { "browseId": "UCx", "params": "STORE" } } } }
        ] } } }
        """#)
        let tabs = YouTubeFeeds.channelTabs(in: json)
        #expect(tabs.map(\.kind) == [.home, .videos, .live, .releases, .other])
        #expect(tabs.first?.selected == true)
        #expect(tabs[1].params == "VIDEOS")
    }

    @Test("channel Shorts tab items get their thumbnail")
    func shortsThumbnail() {
        let json = jsonObject(#"""
        { "shortsLockupViewModel": {
            "onTap": { "innertubeCommand": { "reelWatchEndpoint": {
                "videoId": "s1",
                "thumbnail": { "thumbnails": [
                  { "url": "https://i.ytimg.com/vi/s1/frame0.jpg", "width": 1080, "height": 1920 }
                ] } } } },
            "overlayMetadata": {
              "primaryText": { "content": "A short" },
              "secondaryText": { "content": "8.7K views" } },
            "thumbnailViewModel": { "thumbnailViewModel": { "image": { "sources": [
              { "url": "https://i.ytimg.com/vi/s1/oar2-small.jpg", "width": 405, "height": 608 },
              { "url": "https://i.ytimg.com/vi/s1/oar2.jpg", "width": 405, "height": 720 }
            ] } } }
        } }
        """#)
        let short = YouTubeFeedParser.videos(in: json).first
        #expect(short?.videoId == "s1")
        #expect(short?.isShort == true)
        #expect(short?.thumbnailURL == "https://i.ytimg.com/vi/s1/oar2.jpg")
        #expect(short?.viewCountText == "8.7K views")
    }

    @Test("channel playlist lockups read the count off the thumbnail badge")
    func playlistBadgeCount() {
        let json = jsonObject(#"""
        { "lockupViewModel": {
            "contentId": "PL1",
            "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
            "contentImage": { "collectionThumbnailViewModel": { "primaryThumbnail": { "thumbnailViewModel": {
              "image": { "sources": [ { "url": "https://i.ytimg.com/vi/a/hqdefault.jpg", "width": 480, "height": 270 } ] },
              "overlays": [ { "thumbnailOverlayBadgeViewModel": { "thumbnailBadges": [
                { "thumbnailBadgeViewModel": { "text": "3 videos" } }
              ] } } ]
            } } } },
            "metadata": { "lockupMetadataViewModel": {
              "title": { "content": "Live at The O2" },
              "metadata": { "contentMetadataViewModel": { "metadataRows": [
                { "metadataParts": [ { "text": { "content": "View full playlist", "commandRuns": [
                  { "onTap": { "innertubeCommand": { "browseEndpoint": { "browseId": "VLPL1" } } } }
                ] } } ] }
              ] } }
            } }
        } }
        """#)
        let playlist = YouTubeFeedParser.playlists(in: json).first
        #expect(playlist?.playlistId == "PL1")
        #expect(playlist?.title == "Live at The O2")
        #expect(playlist?.thumbnailURL == "https://i.ytimg.com/vi/a/hqdefault.jpg")
        #expect(playlist?.videoCountText == "3 videos")
    }

    @Test("next page comes from the tab's grid, not the header's About panel")
    func continuationSkipsHeaderPanel() {
        let json = jsonObject(#"""
        {
          "header": { "pageHeaderRenderer": { "content": { "pageHeaderViewModel": { "description": {
            "descriptionPreviewViewModel": { "onTap": { "innertubeCommand": { "showEngagementPanelEndpoint": {
              "engagementPanel": { "engagementPanelSectionListRenderer": { "content": { "sectionListRenderer": {
                "contents": [ { "itemSectionRenderer": { "contents": [
                  { "continuationItemRenderer": { "continuationEndpoint": {
                      "continuationCommand": { "token": "ABOUT" } } } }
                ] } } ]
              } } } }
            } } } }
          } } } } },
          "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [
            { "tabRenderer": { "selected": true, "content": { "richGridRenderer": { "contents": [
              { "continuationItemRenderer": { "continuationEndpoint": {
                  "continuationCommand": { "token": "GRID" } } } }
            ] } } } }
          ] } }
        }
        """#)
        #expect(YouTubeFeedParser.continuation(in: json) == "GRID")
    }

    @Test("watch-next lockups take the channel id from the avatar")
    func relatedChannelFromAvatar() {
        let json = jsonObject(#"""
        { "lockupViewModel": {
            "contentId": "v1",
            "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "metadata": { "lockupMetadataViewModel": {
              "title": { "content": "Epic vs Steam" },
              "image": { "decoratedAvatarViewModel": {
                "rendererContext": { "commandContext": { "onTap": { "innertubeCommand": {
                  "browseEndpoint": { "browseId": "UCabc" } } } } }
              } },
              "metadata": { "contentMetadataViewModel": { "metadataRows": [
                { "metadataParts": [ { "text": { "content": "Some Channel" } } ] },
                { "metadataParts": [ { "text": { "content": "88K views" } } ] }
              ] } }
            } }
        } }
        """#)
        let video = YouTubeFeedParser.videos(in: json).first
        #expect(video?.channelTitle == "Some Channel")
        #expect(video?.channelId == "UCabc")
    }

    @Test("handle drops the tab from a tab link")
    func handleWithoutTab() {
        let json = jsonObject(#"""
        { "header": { "pageHeaderRenderer": {
            "pageTitle": "Tectone",
            "content": { "pageHeaderViewModel": { "attribution": { "attributionViewModel": { "suffix": {
              "commandRuns": [ { "onTap": { "innertubeCommand": { "browseEndpoint": {
                "browseId": "UCx", "canonicalBaseUrl": "/@Tectone/community" } } } } ]
            } } } } }
        } } }
        """#)
        let channel = YouTubeChannelParser.channelPage(in: json).channel
        #expect(channel?.title == "Tectone")
        #expect(channel?.handle == "Tectone")
    }

    @Test("handle comes from the @ row or the vanity URL, not a sister channel's link")
    func handleFromMetadata() {
        let header = #"""
        "header": { "pageHeaderRenderer": {
            "pageTitle": "Asmongold TV",
            "content": { "pageHeaderViewModel": {
              "attribution": { "attributionViewModel": { "suffix": { "commandRuns": [
                { "onTap": { "innertubeCommand": { "browseEndpoint": {
                  "browseId": "UCclips", "canonicalBaseUrl": "/@AsmongoldClips" } } } } ] } } },
              "metadata": { "contentMetadataViewModel": { "metadataRows": [
                { "metadataParts": [ { "text": { "content": "@AsmonTV" } } ] },
                { "metadataParts": [ { "text": { "content": "4.77M subscribers" } },
                                     { "text": { "content": "7.7K videos" } } ] }
              ] } }
            } }
        } }
        """#
        let fromRow = YouTubeChannelParser.channelPage(in: jsonObject("{ \(header) }")).channel
        #expect(fromRow?.handle == "AsmonTV")
        #expect(fromRow?.subscriberCountText == "4.77M subscribers")

        let vanity = #""metadata": { "channelMetadataRenderer": { "vanityChannelUrl": "http://www.youtube.com/@Asmon" } }"#
        let fromVanity = YouTubeChannelParser.channelPage(in: jsonObject("{ \(header), \(vanity) }")).channel
        #expect(fromVanity?.handle == "Asmon")
    }

    @Test("playlistRenderer reads its nested thumbnails")
    func releaseThumbnail() {
        let json = jsonObject(#"""
        { "playlistRenderer": {
            "playlistId": "OLAK1",
            "title": { "simpleText": "Raindrops" },
            "videoCount": "2",
            "thumbnails": [
              { "thumbnails": [ { "url": "https://i.ytimg.com/vi/b/hqdefault.jpg", "width": 480, "height": 270 } ] },
              { "thumbnails": [ { "url": "https://i.ytimg.com/vi/c/default.jpg", "width": 43, "height": 20 } ] }
            ]
        } }
        """#)
        let playlist = YouTubeFeedParser.playlists(in: json).first
        #expect(playlist?.playlistId == "OLAK1")
        #expect(playlist?.thumbnailURL == "https://i.ytimg.com/vi/b/hqdefault.jpg")
    }
}
