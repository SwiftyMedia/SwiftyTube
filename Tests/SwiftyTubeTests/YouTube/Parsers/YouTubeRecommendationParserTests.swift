//
//  YouTubeRecommendationParserTests.swift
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

/// A related-video lockup whose ⋮ sheet lists `items`.
private func lockup(_ videoId: String, menuItems items: String) -> String {
    #"""
    { "lockupViewModel": {
        "contentId": "\#(videoId)",
        "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
        "metadata": { "lockupMetadataViewModel": {
            "title": { "content": "Video \#(videoId)" },
            "menuButton": { "buttonViewModel": { "onTap": { "innertubeCommand": {
                "showSheetCommand": { "panelLoadingStrategy": { "inlineContent": {
                    "sheetViewModel": { "content": { "listViewModel": {
                        "listItems": [\#(items)]
                    } } }
                } } }
            } } } }
        } }
    } }
    """#
}

private let addToQueueItem = #"""
{ "listItemViewModel": {
    "title": { "content": "Add to queue" },
    "leadingImage": { "sources": [{ "clientResource": { "imageName": "ADD_TO_QUEUE_TAIL" } }] },
    "rendererContext": { "commandContext": { "onTap": { "innertubeCommand": {
        "signalServiceEndpoint": { "signal": "CLIENT_SIGNAL" }
    } } } }
} }
"""#

/// Signed in, YouTube adds "Not interested" and "Don't recommend channel",
/// both feedback endpoints; only the first is the one we want. Shaped like
/// a signed-in home feed row (Dec 2026), tokens shortened.
private let notInterestedItems = #"""
{ "listItemViewModel": {
    "title": { "content": "Not interested" },
    "leadingImage": { "sources": [{ "clientResource": { "imageName": "HIDE" } }] },
    "rendererContext": { "commandContext": { "onTap": { "innertubeCommand": {
        "feedbackEndpoint": {
            "feedbackToken": "ni-token",
            "actions": [{ "replaceEnclosingAction": { "item": {
                "notificationMultiActionRenderer": {
                    "responseText": { "simpleText": "Video removed" },
                    "buttons": [{ "buttonRenderer": {
                        "text": { "simpleText": "Undo" },
                        "command": { "undoFeedbackEndpoint": {
                            "undoToken": "ni-undo",
                            "actions": [{ "undoFeedbackAction": { "hack": true } }]
                        } }
                    } }]
                }
            } } }]
        }
    } } } }
} },
{ "listItemViewModel": {
    "title": { "content": "Don't recommend channel" },
    "leadingImage": { "sources": [{ "clientResource": { "imageName": "REMOVE" } }] },
    "rendererContext": { "commandContext": { "onTap": { "innertubeCommand": {
        "feedbackEndpoint": { "feedbackToken": "channel-token" }
    } } } }
} }
"""#

@Suite("Recommendation rows: Not interested and more related videos")
struct YouTubeRecommendationParserTests {
    @Test("A signed-in lockup's Not interested item gives its token and undo token")
    func lockupNotInterested() throws {
        let json = jsonObject(#"{ "items": [\#(lockup("v1", menuItems: addToQueueItem + "," + notInterestedItems))] }"#)
        let video = try #require(YouTubeFeedParser.videos(in: json).first)
        #expect(video.notInterested == YouTubeFeedback(token: "ni-token", undoToken: "ni-undo"))
        #expect(video.dontRecommendChannel == YouTubeFeedback(token: "channel-token"))
    }

    @Test("A signed-out lockup has no Not interested")
    func signedOutLockup() throws {
        let json = jsonObject(#"{ "items": [\#(lockup("v1", menuItems: addToQueueItem))] }"#)
        let video = try #require(YouTubeFeedParser.videos(in: json).first)
        #expect(video.notInterested == nil)
        #expect(video.dontRecommendChannel == nil)
    }

    @Test("An older video renderer's menu item is found by its icon")
    func rendererNotInterested() throws {
        let json = jsonObject(#"""
        { "videoRenderer": {
            "videoId": "v2",
            "title": { "runs": [{ "text": "Old row" }] },
            "menu": { "menuRenderer": { "items": [
                { "menuServiceItemRenderer": {
                    "text": { "runs": [{ "text": "Save to Watch later" }] },
                    "icon": { "iconType": "WATCH_LATER" },
                    "serviceEndpoint": { "playlistEditEndpoint": { "playlistId": "WL" } }
                } },
                { "menuServiceItemRenderer": {
                    "text": { "runs": [{ "text": "Not interested" }] },
                    "icon": { "iconType": "NOT_INTERESTED" },
                    "serviceEndpoint": { "feedbackEndpoint": { "feedbackToken": "old-token" } }
                } }
            ] } }
        } }
        """#)
        let video = try #require(YouTubeFeedParser.videos(in: json).first)
        #expect(video.notInterested == YouTubeFeedback(token: "old-token"))
    }

    @Test("The related continuation is the related list's, not the comments'")
    func relatedContinuation() {
        let json = jsonObject(#"""
        { "contents": { "twoColumnWatchNextResults": {
            "results": { "results": { "contents": [
                { "itemSectionRenderer": {
                    "sectionIdentifier": "comment-item-section",
                    "contents": [{ "continuationItemRenderer": { "continuationEndpoint": {
                        "continuationCommand": { "token": "comments-token" } } } }]
                } }
            ] } },
            "secondaryResults": { "secondaryResults": { "results": [
                \#(lockup("r1", menuItems: addToQueueItem)),
                { "continuationItemRenderer": { "continuationEndpoint": {
                    "continuationCommand": { "token": "related-token" } } } }
            ] } }
        } } }
        """#)
        let watch = YouTubeWatchParser.watch(in: json, videoId: "cur")
        #expect(watch.continuation == "related-token")
        #expect(watch.commentsContinuation == "comments-token")
        #expect(watch.related.map(\.videoId) == ["r1"])
    }

    @Test("A further related batch: its videos in order and the next token")
    func relatedPage() {
        let json = jsonObject(#"""
        { "onResponseReceivedEndpoints": [
            { "appendContinuationItemsAction": {
                "targetId": "watch-next-feed",
                "continuationItems": [
                    \#(lockup("r2", menuItems: addToQueueItem)),
                    \#(lockup("r3", menuItems: notInterestedItems)),
                    { "continuationItemRenderer": { "continuationEndpoint": {
                        "continuationCommand": { "token": "page-3" } } } }
                ]
            } }
        ],
          "engagementPanels": [{ "engagementPanelSectionListRenderer": { "content": {
            "continuationItemRenderer": { "continuationEndpoint": {
                "continuationCommand": { "token": "panel-token" } } }
          } } }]
        }
        """#)
        let page = YouTubeWatchParser.relatedPage(in: json)
        #expect(page.videos.map(\.videoId) == ["r2", "r3"])
        #expect(page.videos.last?.notInterested?.token == "ni-token")
        #expect(page.continuation == "page-3")
    }

    @Test("The last related batch has no next token")
    func lastRelatedPage() {
        let json = jsonObject(#"""
        { "onResponseReceivedEndpoints": [
            { "appendContinuationItemsAction": { "continuationItems": [
                \#(lockup("r9", menuItems: addToQueueItem))
            ] } }
        ] }
        """#)
        let page = YouTubeWatchParser.relatedPage(in: json)
        #expect(page.videos.map(\.videoId) == ["r9"])
        #expect(page.continuation == nil)
    }

    @Test(
        "Watch-next rows: a bare count is the view count, not the date",
        arguments: [
            CompactRow(channel: "Tectone", views: "289K", date: "1d ago", expectedViews: "289K views"),
            CompactRow(channel: "Rick Astley", views: "1.1B", date: "17y ago", expectedViews: "1.1B views"),
            CompactRow(channel: "Some Stream", views: "1.2K watching", date: "Started 2h ago", expectedViews: "1.2K watching"),
            // A channel named with digits alone is still the channel.
            CompactRow(channel: "1975", views: "52K", date: "3w ago", expectedViews: "52K views")
        ]
    )
    func compactRelatedMetadata(_ row: CompactRow) throws {
        // Shaped like a guest watch-next lockup (Dec 2026): the channel has
        // no link, and count and date share the second row.
        let json = jsonObject(#"""
        { "items": [{ "lockupViewModel": {
            "contentId": "r1",
            "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "metadata": { "lockupMetadataViewModel": {
                "title": { "content": "Related" },
                "metadata": { "contentMetadataViewModel": { "metadataRows": [
                    { "metadataParts": [{ "text": { "content": "\#(row.channel)" } }] },
                    { "metadataParts": [
                        { "text": { "content": "\#(row.views)" } },
                        { "text": { "content": "\#(row.date)" } }
                    ] }
                ] } }
            } }
        } }] }
        """#)
        let video = try #require(YouTubeFeedParser.videos(in: json).first)
        #expect(video.channelTitle == row.channel)
        #expect(video.viewCountText == row.expectedViews)
        #expect(video.publishedTimeText == row.date)
    }
}

/// One watch-next row: its channel, count and date parts, and the view
/// count expected back.
struct CompactRow: Sendable, CustomTestStringConvertible {
    let channel: String
    let views: String
    let date: String
    let expectedViews: String

    var testDescription: String { "\(channel) • \(views) • \(date)" }
}
