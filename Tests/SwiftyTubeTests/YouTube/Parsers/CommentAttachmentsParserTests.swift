//
//  CommentAttachmentsParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func jsonObject(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

@Suite("Comment timestamps and GIFs")
struct CommentAttachmentsParserTests {
    /// Shaped like YouTube's response for a comment that's a timestamp and a GIF
    private let gifJSON = jsonObject(#"""
    {
      "onResponseReceivedEndpoints": [
        { "reloadContinuationItemsCommand": { "continuationItems": [
          { "commentThreadRenderer": {
              "commentViewModel": { "commentViewModel": {
                "commentId": "UgzGIF000000000000001",
                "commentSurfaceKey": "comment-surface-1",
                "toolbarStateKey": "state-key-1",
                "toolbarSurfaceKey": "surface-key-1"
              }}
          }}
        ]}}
      ],
      "frameworkUpdates": { "entityBatchUpdate": { "mutations": [
        { "entityKey": "comment-surface-1", "payload": { "commentSurfaceEntityPayload": {
            "key": "comment-surface-1",
            "imageAttachmentViewModel": { "commentImageAttachmentViewModel": {
                "width": 498,
                "height": 498,
                "aspectRatio": 1,
                "image": {
                    "sources": [
                        { "url": "https://i.ytimg.com/c_exp/small_webp_animated.webp", "width": 200, "height": 200 },
                        { "url": "https://i.ytimg.com/c_exp/IMOnLril0kDtY_webp_animated_original_aspect_ratio.webp", "width": 498, "height": 498 }
                    ],
                    "imageFormatHint": "IMAGE_FORMAT_ANIMATED_WEBP"
                },
                "unavailableText": "GIF unavailable"
            }}
        }}},
        { "payload": { "commentEntityPayload": {
            "key": "comment-key-1",
            "author": { "displayName": "@TomásFail" },
            "properties": {
              "commentId": "UgzGIF000000000000001",
              "content": {
                "content": "0:44",
                "commandRuns": [ {
                  "startIndex": 0,
                  "length": 4,
                  "onTap": { "innertubeCommand": {
                    "commandMetadata": { "webCommandMetadata": { "url": "/watch?v=dQw4w9WgXcQ&t=44s" } },
                    "watchEndpoint": { "videoId": "dQw4w9WgXcQ", "startTimeSeconds": 44 }
                  }}
                } ]
              },
              "publishedTime": "22 minutes ago"
            },
            "toolbar": { "likeCountNotliked": "1" }
        }}}
      ]}}
    }
    """#)

    @Test("A timestamp run carries its time and video")
    func timestampRun() {
        let comment = CommentsParser.parseCommentsPage(gifJSON).items.first
        #expect(comment?.runs == [.timestamp(text: "0:44", seconds: 44, videoId: "dQw4w9WgXcQ")])
    }

    @Test("A comment GIF comes through as its largest animated source")
    func gifAttachment() throws {
        let image = try #require(CommentsParser.parseCommentsPage(gifJSON).items.first?.image)
        #expect(image.url.absoluteString == "https://i.ytimg.com/c_exp/IMOnLril0kDtY_webp_animated_original_aspect_ratio.webp")
        #expect(image.width == 498)
        #expect(image.height == 498)
        #expect(image.aspectRatio == 1)
        #expect(image.isAnimated)
    }

    @Test("Comments without a surface entity have no image")
    func noAttachment() throws {
        var json = gifJSON
        var updates = try #require(json["frameworkUpdates"] as? [String: Any])
        var batch = try #require(updates["entityBatchUpdate"] as? [String: Any])
        let mutations = try #require(batch["mutations"] as? [[String: Any]])
        batch["mutations"] = mutations.filter { ($0["payload"] as? [String: Any])?["commentSurfaceEntityPayload"] == nil }
        updates["entityBatchUpdate"] = batch
        json["frameworkUpdates"] = updates
        let comment = try #require(CommentsParser.parseCommentsPage(json).items.first)
        #expect(comment.image == nil)
    }
}
