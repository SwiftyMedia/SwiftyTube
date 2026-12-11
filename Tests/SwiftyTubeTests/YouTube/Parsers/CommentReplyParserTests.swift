//
//  CommentReplyParserTests.swift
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

@Suite("Comment replies")
struct CommentReplyParserTests {
    /// A signed-in comments page: the reply button carries `createReplyParams`
    private let page = jsonObject(#"""
    {
      "onResponseReceivedEndpoints": [
        { "reloadContinuationItemsCommand": { "continuationItems": [
          { "commentThreadRenderer": { "commentViewModel": { "commentViewModel": {
              "commentId": "UgzA", "toolbarSurfaceKey": "surface-a"
          }}}},
          { "commentThreadRenderer": { "commentViewModel": { "commentViewModel": {
              "commentId": "UgzB", "toolbarSurfaceKey": "surface-b"
          }}}}
        ]}}
      ],
      "frameworkUpdates": { "entityBatchUpdate": { "mutations": [
        { "entityKey": "surface-a", "payload": { "engagementToolbarSurfaceEntityPayload": {
            "key": "surface-a",
            "replyCommand": { "innertubeCommand": { "createCommentReplyDialogEndpoint": { "dialog": {
                "commentReplyDialogRenderer": { "replyButton": { "buttonRenderer": { "serviceEndpoint": {
                    "createCommentReplyEndpoint": { "createReplyParams": "REPLY_A" }
                }}}}
            }}}}
        }}},
        { "entityKey": "surface-b", "payload": { "engagementToolbarSurfaceEntityPayload": {
            "key": "surface-b",
            "replyCommand": { "innertubeCommand": { "signInEndpoint": {} } }
        }}}
      ]}}
    }
    """#)

    @Test("Each comment's reply params come from its reply button")
    func replyParams() {
        #expect(CommentsParser.replyParams(in: page) == ["UgzA": "REPLY_A"])
    }

    @Test("Signed out there's nothing to reply with")
    func signedOut() {
        #expect(CommentsParser.replyParams(in: ["frameworkUpdates": [:]]).isEmpty)
    }

    @Test("The posted reply comes back ready to show")
    func createdReply() {
        let response = jsonObject(#"""
        {
          "actions": [ { "createCommentReplyAction": { "contents": {
              "commentViewModel": { "commentId": "UgzA.reply1" }
          }}}],
          "frameworkUpdates": { "entityBatchUpdate": { "mutations": [
            { "payload": { "commentEntityPayload": {
                "key": "c1",
                "author": { "displayName": "@me" },
                "properties": {
                  "commentId": "UgzA.reply1",
                  "content": { "content": "Nice video" },
                  "publishedTime": "now",
                  "replyLevel": 1
                }
            }}}
          ]}}
        }
        """#)
        let reply = CommentsParser.createdReply(in: response)
        #expect(reply?.id == "UgzA.reply1")
        #expect(reply.map { CommentsParser.plainText(for: $0.runs) } == "Nice video")
    }
}
