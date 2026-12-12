//
//  InboxAndHashtagParserTests.swift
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

@Suite("Notifications inbox")
struct YouTubeNotificationsParserTests {
    private let menu = jsonObject(#"""
    {
      "onResponseReceivedEndpoints": [ { "openPopupAction": { "popup": { "multiPageMenuRenderer": { "sections": [
        { "multiPageMenuNotificationSectionRenderer": { "items": [
          { "notificationRenderer": {
              "notificationId": "111",
              "shortMessage": { "simpleText": "Mrwhosetheboss uploaded: The Best Phones" },
              "sentTimeText": { "simpleText": "2 hours ago" },
              "thumbnail": { "thumbnails": [ { "url": "//yt3.ggpht.com/avatar=s88", "width": 88, "height": 88 } ] },
              "videoThumbnail": { "thumbnails": [ { "url": "https://i.ytimg.com/vi/abc/hq.jpg", "width": 480, "height": 360 } ] },
              "navigationEndpoint": { "watchEndpoint": { "videoId": "abc" } },
              "recordClickEndpoint": {
                "commandMetadata": { "webCommandMetadata": { "sendPost": true, "apiUrl": "/youtubei/v1/notification/record_interactions" } },
                "recordNotificationInteractionsEndpoint": { "serializedInteractionsRequest": "CLICK111", "actions": [] }
              },
              "read": false
          }},
          { "notificationRenderer": {
              "notificationId": "222",
              "shortMessage": { "runs": [ { "text": "@someone replied: " }, { "text": "agreed" } ] },
              "navigationEndpoint": { "browseEndpoint": { "browseId": "UCabc" } },
              "read": true
          }},
          { "continuationItemRenderer": { "continuationEndpoint": {
              "continuationCommand": { "token": "NEXT", "request": "CONTINUATION_REQUEST_TYPE_BROWSE" }
          }}}
        ]}}
      ]}}}}]
    }
    """#)

    @Test("The browse inbox keeps its sections in order, with the browse token")
    func browseSections() {
        let inbox = jsonObject(#"""
        { "onResponseReceivedEndpoints": [ { "openPopupAction": { "popup": { "multiPageMenuRenderer": { "sections": [
          { "multiPageMenuNotificationSectionRenderer": {
              "notificationSectionTitle": { "simpleText": "Important" },
              "items": [
                { "notificationRenderer": { "notificationId": "1", "shortMessage": { "simpleText": "A uploaded: One" }, "read": false } },
                { "notificationRenderer": { "notificationId": "2", "shortMessage": { "simpleText": "B uploaded: Two" }, "read": false } }
              ]
          }},
          { "multiPageMenuNotificationSectionRenderer": {
              "notificationSectionTitle": { "runs": [ { "text": "More notifications" } ] },
              "items": [
                { "notificationRenderer": { "notificationId": "3", "shortMessage": { "simpleText": "C is live: Three" }, "read": true } },
                { "continuationItemRenderer": { "continuationEndpoint": {
                    "continuationCommand": { "token": "BROWSE_NEXT", "request": "CONTINUATION_REQUEST_TYPE_BROWSE" }
                }}}
              ]
          }}
        ]}}}}]}
        """#)
        let page = YouTubeNotificationsParser.page(in: inbox)
        #expect(page.items.map(\.id) == ["1", "2", "3"])
        #expect(page.items.map(\.section) == ["Important", "Important", "More notifications"])
        #expect(page.items.map(\.isRead) == [false, false, true])
        #expect(page.continuation == "BROWSE_NEXT")
    }

    @Test("Rows keep their order, text, pictures and target")
    func rows() {
        let page = YouTubeNotificationsParser.page(in: menu)
        #expect(page.items.map(\.id) == ["111", "222"])
        let first = page.items[0]
        #expect(first.message == "Mrwhosetheboss uploaded: The Best Phones")
        #expect(first.sentTimeText == "2 hours ago")
        #expect(first.avatarURL == "https://yt3.ggpht.com/avatar=s88")
        #expect(first.thumbnailURL == "https://i.ytimg.com/vi/abc/hq.jpg")
        #expect(first.isRead == false)
        #expect(first.target == .video(videoId: "abc", startSeconds: nil))
        #expect(page.items[1].message == "@someone replied: agreed")
        #expect(page.items[1].isRead)
        #expect(page.items[1].target == .browse(browseId: "UCabc", params: nil))
        #expect(page.continuation == "NEXT")
    }

    @Test("The click YouTube records, and a saved copy reads back the same")
    func clickAndSaving() throws {
        let page = YouTubeNotificationsParser.page(in: menu)
        #expect(page.items[0].clickRequest == "CLICK111")
        #expect(page.items[1].clickRequest == nil)

        let saved = try JSONEncoder().encode(page.items)
        #expect(try JSONDecoder().decode([YouTubeNotification].self, from: saved) == page.items)
    }

    @Test("The row menu's hide request and opt-outs, which older saved copies lack")
    func menuActions() throws {
        let item = """
        { "notificationRenderer": { "notificationId": "9", "shortMessage": { "simpleText": "A uploaded: One" },
          "contextualMenu": { "menuRenderer": { "items": [
            { "menuServiceItemRenderer": { "text": { "runs": [ { "text": "Hide this notification" } ] },
              "serviceEndpoint": { "recordNotificationInteractionsEndpoint": {
                "serializedInteractionsRequest": "HIDE9", "actions": [ { "hideEnclosingAction": { "notificationId": "9" } } ] } } } },
            { "menuServiceItemRenderer": { "text": { "runs": [ { "text": "Turn off all from A" } ] },
              "serviceEndpoint": { "notificationOptOutEndpoint": {
                "optOutText": { "runs": [ { "text": "Turn off all from " }, { "text": "A" } ] },
                "serializedOptOut": "OPTA", "serializedRecordInteractionsRequest": "RECA" } } } }
          ] } } } }
        """
        let json = try JSONSerialization.jsonObject(with: Data(item.utf8)) as? [String: Any]
        let renderer = try #require(json?["notificationRenderer"] as? [String: Any])
        let notification = try #require(YouTubeNotificationsParser.notification(from: renderer))
        #expect(notification.hideRequest == "HIDE9")
        #expect(notification.optOuts == [.init(title: "Turn off all from A", serializedOptOut: "OPTA", recordRequest: "RECA")])

        // A copy saved before these existed still reads back
        let old = #"[{"id":"1","message":"m","isRead":false}]"#
        let restored = try JSONDecoder().decode([YouTubeNotification].self, from: Data(old.utf8))
        #expect(restored.first?.hideRequest == nil)
        #expect(restored.first?.optOuts == nil)
    }

    @Test("Banners separate who it's from and what happened")
    func banners() {
        func banner(_ message: String, _ target: YouTubeNotification.Target? = nil) -> [String]? {
            YouTubeNotificationsParser.banner(for: YouTubeNotification(id: "1", message: message, target: target))
                .map { [$0.title, $0.body] }
        }
        #expect(banner("Mrwhosetheboss uploaded: The Best Phones") == ["Mrwhosetheboss", "New video: The Best Phones"])
        #expect(banner("Spjoti uploaded: fumbling #anime", .short(videoId: "s1")) == ["Spjoti", "New Short: fumbling #anime"])
        #expect(banner("JiDionPremium posted \"Blessing yall boys…\"") == ["JiDionPremium", "New post: Blessing yall boys…"])
        #expect(banner("Lofi Girl is live now: beats to relax") == ["Lofi Girl", "Live now: beats to relax"])
        #expect(banner("@someone replied: I uploaded: mine too") == ["@someone", "Replied: I uploaded: mine too"])
        #expect(banner("Your video was approved") == nil)
    }

    @Test("Shorts, wrapped commands and the web address")
    func targets() {
        let short = jsonObject(#"{ "reelWatchEndpoint": { "videoId": "s1" } }"#)
        #expect(YouTubeNotificationsParser.target(in: short) == .short(videoId: "s1"))

        let wrapped = jsonObject(#"""
        { "commandMetadata": { "webCommandMetadata": { "url": "/post/UgkxPOST" } },
          "commandExecutorCommand": { "commands": [
            { "markNotificationsReadCommand": {} },
            { "browseEndpoint": { "browseId": "FEpost_detail", "params": "P" } }
          ]}}
        """#)
        #expect(YouTubeNotificationsParser.target(in: wrapped) == .browse(browseId: "FEpost_detail", params: "P"))
        #expect(YouTubeNotificationsParser.webURL(in: wrapped) == "https://www.youtube.com/post/UgkxPOST")

        let resolved = jsonObject(#"{ "endpoint": { "watchEndpoint": { "videoId": "v9", "startTimeSeconds": 12 } } }"#)
        #expect(YouTubeNotificationsParser.target(inResolved: resolved) == .video(videoId: "v9", startSeconds: 12))
    }

    @Test("Older pages come as appended items, with the next token")
    func continuationPage() {
        let older = jsonObject(#"""
        {
          "onResponseReceivedEndpoints": [ { "appendContinuationItemsAction": { "continuationItems": [
            { "notificationRenderer": {
                "notificationId": "333",
                "shortMessage": { "simpleText": "Lofi Girl is live now: beats to relax" },
                "navigationEndpoint": { "watchEndpoint": { "videoId": "live1" } }
            }},
            { "notificationRenderer": {
                "notificationId": "444",
                "shortMessage": { "simpleText": "Spjoti uploaded: fumbling" },
                "navigationEndpoint": { "reelWatchEndpoint": { "videoId": "s1" } }
            }},
            { "continuationItemRenderer": { "continuationEndpoint": {
                "continuationCommand": { "token": "NEXT2", "request": "CONTINUATION_REQUEST_TYPE_BROWSE" }
            }}}
          ]}}]
        }
        """#)
        let page = YouTubeNotificationsParser.page(in: older)
        #expect(page.items.map(\.id) == ["333", "444"])
        #expect(page.items[1].target == .short(videoId: "s1"))
        #expect(page.continuation == "NEXT2")

        let last = jsonObject(#"{ "onResponseReceivedEndpoints": [ { "appendContinuationItemsAction": { "continuationItems": [] } } ] }"#)
        #expect(YouTubeNotificationsParser.page(in: last).items.isEmpty)
        #expect(YouTubeNotificationsParser.page(in: last).continuation == nil)
    }

    @Test("Without ids, identical messages stay apart by their click, not their age")
    func fallbackIds() {
        let menu = jsonObject(#"""
        { "items": [
          { "notificationRenderer": { "shortMessage": { "simpleText": "Your video was approved" },
              "sentTimeText": { "simpleText": "1 day ago" },
              "recordClickEndpoint": { "recordNotificationInteractionsEndpoint": { "serializedInteractionsRequest": "C1" } } }},
          { "notificationRenderer": { "shortMessage": { "simpleText": "Your video was approved" },
              "sentTimeText": { "simpleText": "3 days ago" },
              "recordClickEndpoint": { "recordNotificationInteractionsEndpoint": { "serializedInteractionsRequest": "C3" } } }}
        ]}
        """#)
        let ids = YouTubeNotificationsParser.page(in: menu).items.map(\.id)
        #expect(ids == ["Your video was approved|C1", "Your video was approved|C3"])
    }

    @Test("The web address is the endpoint's own before a nested command's")
    func webURLPrefersTopLevel() {
        let endpoint = jsonObject(#"""
        { "commandMetadata": { "webCommandMetadata": { "url": "/watch?v=top" } },
          "commandExecutorCommand": { "commands": [
            { "commandMetadata": { "webCommandMetadata": { "url": "/nested-a" } }, "browseEndpoint": { "browseId": "A" } },
            { "commandMetadata": { "webCommandMetadata": { "url": "/nested-b" } }, "browseEndpoint": { "browseId": "B" } }
          ]}}
        """#)
        #expect(YouTubeNotificationsParser.webURL(in: endpoint) == "https://www.youtube.com/watch?v=top")

        let nestedOnly = jsonObject(#"""
        { "commandExecutorCommand": { "commands": [
            { "commandMetadata": { "webCommandMetadata": { "url": "https://www.youtube.com/post/P" } } }
        ]}}
        """#)
        #expect(YouTubeNotificationsParser.webURL(in: nestedOnly) == "https://www.youtube.com/post/P")
        #expect(YouTubeNotificationsParser.webURL(in: [:]) == nil)
    }

    @Test("The unread count comes plain or as an action")
    func unseenCount() {
        #expect(YouTubeNotificationsParser.unseenCount(in: ["unseenCount": 4]) == 4)
        let action = jsonObject(#"{ "actions": [ { "updateNotificationsUnseenCountAction": { "unseenCount": "12" } } ] }"#)
        #expect(YouTubeNotificationsParser.unseenCount(in: action) == 12)
        #expect(YouTubeNotificationsParser.unseenCount(in: [:]) == nil)
    }
}

@Suite("Hashtag pages")
struct YouTubeHashtagParserTests {
    @Test("A resolved hashtag link gives its browse params")
    func resolved() {
        let json = jsonObject(#"""
        { "endpoint": { "browseEndpoint": { "browseId": "FEhashtag", "params": "6gUNCgltaW5lY3JhZnQYAQ%3D%3D" } } }
        """#)
        #expect(YouTubeHashtagParser.browseParams(inResolved: json) == "6gUNCgltaW5lY3JhZnQYAQ%3D%3D")
        let channel = jsonObject(#"{ "endpoint": { "browseEndpoint": { "browseId": "UCabc" } } }"#)
        #expect(YouTubeHashtagParser.browseParams(inResolved: channel) == nil)
    }

    @Test("The page has its title, counts and videos")
    func page() {
        let json = jsonObject(#"""
        {
          "header": { "pageHeaderRenderer": {
            "pageTitle": "#minecraft",
            "content": { "pageHeaderViewModel": { "metadata": { "contentMetadataViewModel": {
              "metadataRows": [ { "metadataParts": [ { "text": { "content": "49M videos • 5.8M channels" } } ] } ]
            }}}}
          }},
          "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [ { "tabRenderer": { "content": {
            "richGridRenderer": { "contents": [
              { "richItemRenderer": { "content": { "videoRenderer": {
                  "videoId": "vid1",
                  "title": { "runs": [ { "text": "Building a castle" } ] },
                  "lengthText": { "simpleText": "12:01" }
              }}}}
            ]}
          }}}]}}
        }
        """#)
        let page = YouTubeHashtagParser.page(in: json, tag: "minecraft")
        #expect(page.title == "#minecraft")
        #expect(page.statsText == "49M videos • 5.8M channels")
        #expect(page.videos.map(\.videoId) == ["vid1"])
    }
}
