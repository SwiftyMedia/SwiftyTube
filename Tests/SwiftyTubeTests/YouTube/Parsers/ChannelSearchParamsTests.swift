//
//  ChannelSearchParamsTests.swift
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

@Suite("Channel search tab")
struct ChannelSearchParamsTests {
    private let channelPage = jsonObject(#"""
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
        let page = jsonObject(#"""
        {"contents": {"singleColumnBrowseResultsRenderer": {"tabs": [
          {"expandableTabRenderer": {"endpoint": {"browseEndpoint": {"params": "app-search"}}}}
        ]}}}
        """#)
        #expect(YouTubeFeeds.channelSearchParams(in: page) == "app-search")
    }

    @Test("No Search tab, no params")
    func missing() {
        #expect(YouTubeFeeds.channelSearchParams(in: [:]) == nil)
        let tabsOnly = jsonObject(#"""
        {"contents": {"twoColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"title": "Videos"}}]}}}
        """#)
        #expect(YouTubeFeeds.channelSearchParams(in: tabsOnly) == nil)
    }
}
