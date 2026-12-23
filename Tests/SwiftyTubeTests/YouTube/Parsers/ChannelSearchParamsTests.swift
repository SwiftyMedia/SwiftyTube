//
//  ChannelSearchParamsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Channel search tab")
struct ChannelSearchParamsTests {
    private let channelPage = jsonNode(#"""
    {"contents": {"twoColumnBrowseResultsRenderer": {"tabs": [
      {"tabRenderer": {"title": "Posts", "selected": true,
        "endpoint": {"browseEndpoint": {"browseId": "UCabc", "params": "posts-params"}}}},
      {"expandableTabRenderer": {"title": "Search",
        "endpoint": {"browseEndpoint": {"browseId": "UCabc", "params": "search-params"}}}}
    ]}}}
    """#)

    @Test("The Search tab gives its params, beside the ordinary tabs")
    func twoColumn() {
        #expect(YouTubeFeeds.channelSearchParams(in: channelPage) == "search-params")
        #expect(YouTubeFeeds.channelTabs(in: channelPage).map(\.title) == ["Posts"])
    }

    @Test("The single-column layout has its Search tab too")
    func singleColumn() {
        let page = jsonNode(#"""
        {"contents": {"singleColumnBrowseResultsRenderer": {"tabs": [
          {"expandableTabRenderer": {"endpoint": {"browseEndpoint": {"params": "app-search"}}}}
        ]}}}
        """#)
        #expect(YouTubeFeeds.channelSearchParams(in: page) == "app-search")
    }

    @Test("No Search tab, no params")
    func missing() {
        #expect(YouTubeFeeds.channelSearchParams(in: .empty) == nil)
        let tabsOnly = jsonNode(#"""
        {"contents": {"twoColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"title": "Videos"}}]}}}
        """#)
        #expect(YouTubeFeeds.channelSearchParams(in: tabsOnly) == nil)
    }
}
