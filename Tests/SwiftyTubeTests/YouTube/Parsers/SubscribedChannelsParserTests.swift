//
//  SubscribedChannelsParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Subscriptions list")
struct SubscribedChannelsParserTests {
    @Test("A subscriptions list row gives the handle and subscriber count")
    func subscribedChannelRow() throws {
        let page = try #require(JSONSerialization.jsonObject(with: Data("""
        {"contents": {"itemSectionRenderer": {"contents": [{"channelRenderer": {
          "channelId": "UCxyz",
          "title": {"simpleText": "A Channel"},
          "thumbnail": {"thumbnails": [{"url": "//yt3.example/av"}]},
          "subscriberCountText": {"simpleText": "@achannel"},
          "videoCountText": {"simpleText": "1.2M subscribers"}
        }}]}}}
        """.utf8)) as? [String: Any])
        let channel = try #require(YouTubeFeedParser.channels(in: .converted(page)).first)
        #expect(channel.channelId == "UCxyz")
        #expect(channel.handle == "achannel")
        #expect(channel.subscriberCountText == "1.2M subscribers")
        #expect(channel.thumbnailURL == "https://yt3.example/av")
    }
}
