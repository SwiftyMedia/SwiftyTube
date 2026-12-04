//
//  LiveChatParserTests.swift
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

/// Shapes copied from real `get_live_chat` responses, trimmed.
@Suite("Live chat parser")
struct LiveChatParserTests {
    private let firstPage = jsonObject(#"""
    { "continuationContents": { "liveChatContinuation": {
      "continuations": [{ "invalidationContinuationData": { "timeoutMs": 10000, "continuation": "NEXT" } }],
      "actions": [
        { "addChatItemAction": { "item": { "liveChatTextMessageRenderer": {
            "id": "m1", "timestampUsec": "1796392412246364",
            "authorName": { "simpleText": "@viewer" },
            "authorExternalChannelId": "UCviewer",
            "authorPhoto": { "thumbnails": [{ "url": "https://a/s32" }, { "url": "https://a/s64" }] },
            "authorBadges": [
              { "liveChatAuthorBadgeRenderer": { "icon": { "iconType": "MODERATOR" }, "tooltip": "Moderator" } },
              { "liveChatAuthorBadgeRenderer": { "customThumbnail": { "thumbnails": [{ "url": "//yt3/badge" }] },
                "tooltip": "Member (6 months)" } }
            ],
            "message": { "runs": [
              { "text": "hi " },
              { "emoji": { "emojiId": "😂", "shortcuts": [":joy:"], "isCustomEmoji": false } },
              { "emoji": { "emojiId": "UC/abc", "shortcuts": [":hand-pink-waving:"], "isCustomEmoji": true,
                "image": { "thumbnails": [{ "url": "https://e/24" }, { "url": "https://e/48" }] } } },
              { "text": "site", "navigationEndpoint": { "urlEndpoint": {
                "url": "https://www.youtube.com/redirect?q=https%3A%2F%2Fexample.com%2F" } } }
            ] }
        } } } },
        { "addChatItemAction": { "item": { "liveChatPaidMessageRenderer": {
            "id": "m2", "authorName": { "simpleText": "@fan" },
            "purchaseAmountText": { "simpleText": "$5.00" },
            "headerBackgroundColor": 4278239141, "bodyBackgroundColor": 4280150454,
            "message": { "runs": [{ "text": "great stream" }] }
        } } } },
        { "addChatItemAction": { "item": { "liveChatMembershipItemRenderer": {
            "id": "m3", "authorName": { "simpleText": "@newbie" },
            "headerSubtext": { "runs": [{ "text": "Welcome to " }, { "text": "Channel" }, { "text": "!" }] }
        } } } },
        { "addChatItemAction": { "item": { "liveChatSponsorshipsGiftPurchaseAnnouncementRenderer": {
            "id": "m4", "authorExternalChannelId": "UCgifter",
            "header": { "liveChatSponsorshipsHeaderRenderer": {
              "authorName": { "simpleText": "@gifter" },
              "primaryText": { "runs": [{ "text": "Gifted " }, { "text": "5" }, { "text": " memberships" }] }
            } }
        } } } },
        { "addChatItemAction": { "item": { "liveChatPlaceholderItemRenderer": { "id": "ph" } } } },
        { "addChatItemAction": { "item": { "liveChatViewerEngagementMessageRenderer": {
            "id": "sys", "message": { "runs": [{ "text": "Welcome to live chat!" }] }
        } } } },
        { "removeChatItemAction": { "targetItemId": "old" } },
        { "markChatItemAsDeletedAction": { "targetItemId": "m9",
            "deletedStateMessage": { "runs": [{ "text": "[message deleted]" }] } } },
        { "markChatItemsByAuthorAsDeletedAction": { "externalChannelId": "UCspam" } }
      ],
      "header": { "liveChatHeaderRenderer": { "viewSelector": { "sortFilterSubMenuRenderer": { "subMenuItems": [
        { "title": "Top chat", "selected": true,
          "continuation": { "reloadContinuationData": { "continuation": "TOP" } } },
        { "title": "Live chat", "selected": false,
          "continuation": { "reloadContinuationData": { "continuation": "ALL" } } }
      ] } } } },
      "actionPanel": { "messageRenderer": {
        "button": { "buttonRenderer": {
          "text": { "simpleText": "Sign in to chat" },
          "navigationEndpoint": { "signInEndpoint": { } }
        } }
      } }
    } } }
    """#)

    @Test("Polling token, interval and view switch")
    func pageChrome() {
        let page = LiveChatParser.page(in: firstPage)
        #expect(page.continuation == "NEXT")
        #expect(page.pollInterval == 10)
        #expect(page.viewOptions.map(\.title) == ["Top chat", "Live chat"])
        #expect(page.viewOptions.map(\.continuation) == ["TOP", "ALL"])
        #expect(page.viewOptions.first?.isSelected == true)
        #expect(page.requiresSignIn)
        #expect(page.restrictionMessage == "Sign in to chat")
        #expect(page.input == nil)
    }

    @Test("Text message with emoji, link and badges")
    func textMessage() throws {
        let page = LiveChatParser.page(in: firstPage)
        guard case .add(let message)? = page.actions.first else {
            Issue.record("first action should add a message")
            return
        }
        #expect(message.id == "m1")
        #expect(message.kind == .text)
        #expect(message.authorName == "@viewer")
        #expect(message.authorChannelId == "UCviewer")
        #expect(message.authorPhotoURL == "https://a/s64")
        #expect(message.isModerator)
        #expect(message.isMember)
        #expect(message.badges.last?.imageURL == "https://yt3/badge")
        #expect(message.runs == [
            .text("hi "),
            .text("😂"),
            .emoji(id: "UC/abc", shortcut: ":hand-pink-waving:", imageURL: "https://e/48"),
            .link(text: "site", url: "https://example.com/")
        ])
        #expect(message.plainText == "hi 😂:hand-pink-waving:site")
        let timestamp = try #require(message.timestamp)
        #expect(abs(timestamp.timeIntervalSince1970 - 1_796_392_412.246364) < 0.001)
    }

    @Test("Paid, membership, gift and system messages; placeholders skipped")
    func specialMessages() {
        let added = LiveChatParser.page(in: firstPage).actions.compactMap { action -> LiveChatMessage? in
            if case .add(let message) = action { return message }
            return nil
        }
        #expect(added.map(\.id) == ["m1", "m2", "m3", "m4", "sys"])
        #expect(added[1].kind == .superChat(amount: "$5.00", headerColor: 4_278_239_141, bodyColor: 4_280_150_454))
        #expect(added[1].plainText == "great stream")
        #expect(added[2].kind == .membership(header: "Welcome to Channel!"))
        #expect(added[3].kind == .membershipGift(header: "Gifted 5 memberships"))
        #expect(added[3].authorName == "@gifter")
        #expect(added[3].authorChannelId == "UCgifter")
        #expect(added[4].kind == .system)
        #expect(added[4].plainText == "Welcome to live chat!")
    }

    @Test("Removal and moderation actions")
    func moderationActions() {
        let actions = LiveChatParser.page(in: firstPage).actions
        #expect(actions.contains(.remove(id: "old")))
        #expect(actions.contains(.markDeleted(id: "m9", text: "[message deleted]")))
        #expect(actions.contains(.markAuthorDeleted(channelId: "UCspam", text: nil)))
    }

    @Test("Signed-in input panel exposes send params")
    func inputPanel() {
        let page = LiveChatParser.page(in: jsonObject(#"""
        { "continuationContents": { "liveChatContinuation": {
          "continuations": [{ "timedContinuationData": { "timeoutMs": 5000, "continuation": "T" } }],
          "actionPanel": { "liveChatMessageInputRenderer": {
            "inputField": { "liveChatTextInputFieldRenderer": { "placeholder": { "runs": [{ "text": "Chat..." }] } } },
            "sendButton": { "buttonRenderer": { "serviceEndpoint": {
              "sendLiveChatMessageEndpoint": { "params": "SEND" } } } }
          } }
        } } }
        """#))
        #expect(page.input == LiveChatInput(sendParams: "SEND", placeholder: "Chat..."))
        #expect(page.continuation == "T")
        #expect(page.pollInterval == 5)
        #expect(!page.requiresSignIn)
    }

    @Test("Restricted chat explains why")
    func restrictedPanel() {
        let page = LiveChatParser.page(in: jsonObject(#"""
        { "continuationContents": { "liveChatContinuation": {
          "actionPanel": { "liveChatRestrictedParticipationRenderer": {
            "message": { "runs": [{ "text": "Subscribers-only mode" }] } } }
        } } }
        """#))
        #expect(page.input == nil)
        #expect(page.restrictionMessage == "Subscribers-only mode")
    }

    @Test("An ended chat has no continuation")
    func endedChat() {
        let page = LiveChatParser.page(in: jsonObject(#"{ "responseContext": {} }"#))
        #expect(page.continuation == nil)
        #expect(page.actions.isEmpty)
    }

    @Test("Chat source from /next: live, replay, or disabled with a reason")
    func chatSource() {
        let live = jsonObject(#"""
        { "contents": { "twoColumnWatchNextResults": { "conversationBar": { "liveChatRenderer": {
          "continuations": [{ "reloadContinuationData": { "continuation": "START" } }]
        } } } } }
        """#)
        let replay = jsonObject(#"""
        { "contents": { "twoColumnWatchNextResults": { "conversationBar": { "liveChatRenderer": {
          "isReplay": true,
          "continuations": [{ "reloadContinuationData": { "continuation": "REPLAY" } }]
        } } } } }
        """#)
        let disabled = jsonObject(#"""
        { "contents": { "twoColumnWatchNextResults": { "conversationBar": { "conversationBarRenderer": {
          "availabilityMessage": { "messageRenderer": { "text": { "runs": [
            { "text": "Chat is disabled for this live stream." }
          ] } } }
        } } } } }
        """#)
        #expect(LiveChatParser.source(inNext: live) == LiveChatSource(continuation: "START", isReplay: false))
        #expect(LiveChatParser.source(inNext: replay) == LiveChatSource(continuation: "REPLAY", isReplay: true))
        #expect(LiveChatParser.source(inNext: disabled) == nil)

        let liveWatch = YouTubeWatchParser.watch(in: live, videoId: "x")
        #expect(liveWatch.liveChat?.continuation == "START")
        #expect(liveWatch.chatUnavailableMessage == nil)
        let disabledWatch = YouTubeWatchParser.watch(in: disabled, videoId: "x")
        #expect(disabledWatch.liveChat == nil)
        #expect(disabledWatch.chatUnavailableMessage == "Chat is disabled for this live stream.")
    }

    @Test("Replay batches: offsets, next and seek tokens, replay views")
    func replayPage() {
        let json = jsonObject(#"""
        { "continuationContents": { "liveChatContinuation": {
          "isReplay": true,
          "continuations": [
            { "liveChatReplayContinuationData": { "timeUntilLastMessageMsec": 5000, "continuation": "NEXT" } },
            { "playerSeekContinuationData": { "continuation": "SEEK" } }
          ],
          "header": { "liveChatHeaderRenderer": { "viewSelector": { "sortFilterSubMenuRenderer": { "subMenuItems": [
            { "title": "Top chat replay", "selected": true,
              "continuation": { "reloadContinuationData": { "continuation": "TOP" } } },
            { "title": "Live chat replay", "selected": false,
              "continuation": { "reloadContinuationData": { "continuation": "ALL" } } }
          ] } } } },
          "actions": [
            { "replayChatItemAction": { "videoOffsetTimeMsec": "13906", "actions": [
              { "addChatItemAction": { "item": { "liveChatTextMessageRenderer": {
                "id": "late", "authorName": { "simpleText": "@b" }, "message": { "runs": [{ "text": "second" }] }
              } } } }
            ] } },
            { "replayChatItemAction": { "videoOffsetTimeMsec": "0", "actions": [
              { "addChatItemAction": { "item": { "liveChatViewerEngagementMessageRenderer": {
                "id": "welcome", "message": { "runs": [{ "text": "Live chat replay is on." }] }
              } } } }
            ] } },
            { "replayChatItemAction": { "videoOffsetTimeMsec": "56579", "actions": [
              { "addBannerToLiveChatCommand": { "bannerRenderer": {} } }
            ] } },
            { "replayChatItemAction": { "videoOffsetTimeMsec": "13787", "actions": [
              { "addChatItemAction": { "item": { "liveChatTextMessageRenderer": {
                "id": "early", "authorName": { "simpleText": "@a" }, "message": { "runs": [{ "text": "first" }] }
              } } } }
            ] } }
          ]
        } } }
        """#)
        let page = LiveChatParser.replayPage(in: json)
        #expect(page.continuation == "NEXT")
        #expect(page.seekContinuation == "SEEK")
        #expect(page.viewOptions.map(\.title) == ["Top chat replay", "Live chat replay"])
        #expect(page.viewOptions.first?.continuation == "TOP")
        // Sorted by offset; the pinned banner isn't a message.
        #expect(page.items.map(\.offset) == [0, 13.787, 13.906])
        let ids = page.items.compactMap { item -> String? in
            if case .add(let message) = item.action { return message.id }
            return nil
        }
        #expect(ids == ["welcome", "early", "late"])

        let ended = LiveChatParser.replayPage(in: jsonObject(#"{ "responseContext": {} }"#))
        #expect(ended.items.isEmpty)
        #expect(ended.continuation == nil)
    }

    @Test("Sent message echo")
    func sentMessage() {
        let echo = jsonObject(#"""
        { "actions": [{ "addChatItemAction": { "item": { "liveChatTextMessageRenderer": {
          "id": "mine", "authorName": { "simpleText": "@me" }, "message": { "runs": [{ "text": "hello" }] }
        } } } }] }
        """#)
        #expect(LiveChatParser.sentMessage(in: echo)?.plainText == "hello")
    }

    @Test("Watch page marks live videos and reads 'watching now'")
    func watchLiveFlag() {
        let next = jsonObject(#"""
        { "contents": { "twoColumnWatchNextResults": { "results": { "results": { "contents": [
          { "videoPrimaryInfoRenderer": {
              "title": { "runs": [{ "text": "News" }] },
              "viewCount": { "videoViewCountRenderer": {
                "viewCount": { "runs": [{ "text": "888" }, { "text": " watching now" }] },
                "isLive": true } }
          } }
        ] } } } } }
        """#)
        let video = YouTubeWatchParser.watch(in: next, videoId: "live").video
        #expect(video?.isLive == true)
        #expect(video?.viewCountText == "888 watching now")
    }
}
