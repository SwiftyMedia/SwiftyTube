//
//  ChannelUploadsTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 22/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Channel uploads feed")
struct ChannelUploadsTests {
    private static let now = Date(timeIntervalSince1970: 1_798_000_000)

    private static func entry(id: String, title: String, path: String, published: String, views: Int) -> String {
        """
        <entry>
          <id>yt:video:\(id)</id>
          <yt:videoId>\(id)</yt:videoId>
          <yt:channelId>UCsooa4yRKGN_zEE8iknghZA</yt:channelId>
          <title>\(title)</title>
          <link rel="alternate" href="https://www.youtube.com/\(path)\(id)"/>
          <author><name>TED-Ed</name><uri>https://www.youtube.com/channel/UCsooa4yRKGN_zEE8iknghZA</uri></author>
          <published>\(published)</published>
          <media:group>
            <media:title>Not this one</media:title>
            <media:thumbnail url="https://i3.ytimg.com/vi/\(id)/hqdefault.jpg" width="480" height="360"/>
            <media:community><media:statistics views="\(views)"/></media:community>
          </media:group>
        </entry>
        """
    }

    private static func feed(_ entries: String...) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
          <title>TED-Ed</title>
          <link rel="alternate" href="https://www.youtube.com/channel/UCsooa4yRKGN_zEE8iknghZA"/>
          <published>2011-02-26T00:00:00+00:00</published>
          \(entries.joined())
        </feed>
        """.utf8)
    }

    @Test("entries become videos, newest first")
    func entries() throws {
        let uploads = try ChannelUploads.parse(data: Self.feed(
            Self.entry(id: "older", title: "Old", path: "watch?v=", published: "2026-01-01T00:00:00+00:00", views: 0),
            Self.entry(id: "newer", title: "Q&amp;A &lt;3", path: "shorts/", published: "2026-12-22T00:00:00+00:00", views: 12345)
        ), now: Self.now)
        #expect(uploads.map(\.video.videoId) == ["newer", "older"])

        let newest = try #require(uploads.first?.video)
        #expect(newest.title == "Q&A <3")
        #expect(newest.channelTitle == "TED-Ed")
        #expect(newest.channelId == "UCsooa4yRKGN_zEE8iknghZA")
        #expect(newest.thumbnailURL == "https://i3.ytimg.com/vi/newer/hqdefault.jpg")
        #expect(newest.viewCountText == "12,345 views")
        #expect(newest.shortViewCountText == "12K views")
        #expect(newest.isShort)
        #expect(newest.publishedAt == uploads.first?.publishedAt)

        let oldest = try #require(uploads.last?.video)
        #expect(oldest.viewCountText == nil)
        #expect(!oldest.isShort)
    }

    @Test("a channel without videos has an empty feed")
    func emptyFeed() throws {
        #expect(try ChannelUploads.parse(data: Self.feed()).isEmpty)
    }

    @Test("a page that isn't a feed, or was cut off, is an error", arguments: [
        "<html><body>Before you continue to YouTube</body></html>", "", "<feed><entry>"
    ])
    func notAFeed(page: String) {
        #expect(throws: InnerTubeError.self) { try ChannelUploads.parse(data: Data(page.utf8)) }
    }

    @Test("times read as YouTube's do", arguments: [
        (30, "30 seconds ago"), (60, "1 minute ago"), (7200, "2 hours ago"), (86400, "1 day ago"),
        (13 * 86400, "13 days ago"), (14 * 86400, "2 weeks ago"), (45 * 86400, "1 month ago"), (800 * 86400, "2 years ago"),
        (-50, "0 seconds ago")
    ])
    func timeAgo(seconds: Int, text: String) {
        #expect(ChannelUploads.timeAgo(from: Self.now.addingTimeInterval(-Double(seconds)), to: Self.now) == text)
    }
}
