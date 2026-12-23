//
//  YouTubeMusicParsersTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube Music parsers")
struct YouTubeMusicParsersTests {
    // MARK: - Search suggestions

    @Test("Suggestions parse text, query, params, browseId")
    func suggestions() {
        let json: [String: Any] = [
            "contents": [
                "searchSuggestionsSectionRenderer": [
                    "contents": [
                        ["searchSuggestionRenderer": [
                            "suggestion": ["runs": [["text": "daft punk"]]],
                            "navigationEndpoint": ["searchEndpoint": [
                                "query": "daft punk",
                                "params": "EgWKAQIIAWoMEA4QChADEAQQCRAF"
                            ]]
                        ]],
                        ["searchSuggestionRenderer": [
                            "suggestion": ["runs": [["text": "daft punk album"]]],
                            "navigationEndpoint": ["searchEndpoint": [
                                "query": "daft punk album",
                                "browseId": "UCxyz"
                            ]]
                        ]]
                    ]
                ]
            ]
        ]
        let result = YouTubeMusicSearchParser.suggestions(in: .converted(json))
        #expect(result.count == 2)
        #expect(result[0].text == "daft punk")
        #expect(result[0].query == "daft punk")
        #expect(result[0].params == "EgWKAQIIAWoMEA4QChADEAQQCRAF")
        #expect(result[1].browseId == "UCxyz")
    }

    // MARK: - Queue

    @Test("Queue parses panel and shelf rows, splits autoplay")
    func queue() throws {
        let json = #"""
        {
          "contents": {"singleColumnBrowseResultsRenderer": {"tabs": [{"tabRenderer": {"content": {
            "musicQueueRenderer": {"content": {
              "musicShelfRenderer": {
                "title": {"runs": [{"text": "Up next"}]},
                "content": {"musicShelfContentsRenderer": {"contents": [
                  {"playlistPanelVideoRenderer": {
                    "videoId": "vid1",
                    "title": {"runs": [{"text": "Song One"}]},
                    "longBylineText": {"runs": [{"text": "Artist A"}]},
                    "lengthText": {"runs": [{"text": "3:30"}]},
                    "thumbnail": {"thumbnails": [{"url": "https://i.ytimg.com/vi/vid1/hqdefault.jpg", "width": 100, "height": 100}]}
                  }},
                  {"musicResponsiveListItemRenderer": {
                    "videoId": "vid2",
                    "flexColumns": [
                      {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Song Two"}]}}},
                      {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Artist B"}]}}},
                      {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Album X"}]}}}
                    ],
                    "badges": [{"musicInlineBadgeRenderer": {"text": {"runs": [{"text": "4:05"}]}}}]
                  }}
                ]}}
              },
              "secondaryContent": {"musicShelfRenderer": {
                "title": {"runs": [{"text": "Autoplay"}]},
                "contents": [{"playlistPanelVideoRenderer": {
                  "videoId": "vid3", "title": {"runs": [{"text": "Song Three"}]}
                }}]
              }}
            }}
          }}}]}}}
        """#
        let parsed = try #require(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let queue = YouTubeMusicQueueParser.queue(in: .converted(parsed))
        #expect(queue.items.map(\.videoId) == ["vid1", "vid2"])
        #expect(queue.items[0].title == "Song One")
        #expect(queue.items[0].artists == ["Artist A"])
        #expect(queue.items[0].duration == 210)
        #expect(queue.items[1].title == "Song Two")
        #expect(queue.autoplay.map(\.videoId) == ["vid3"])
    }

    // MARK: - Shelves

    @Test("Shelves group songs under titles")
    func shelves() throws {
        let json = #"""
        {"contents":{"sectionListRenderer":{"contents":[
          {"musicShelfRenderer":{
            "title":{"runs":[{"text":"Songs"}]},
            "contents":[{"musicResponsiveListItemRenderer":{
              "videoId":"s1",
              "flexColumns":[
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Track"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Artist"}]}}}
              ]
            }}]
          }},
          {"musicShelfRenderer":{
            "title":{"runs":[{"text":"Albums"}]},
            "contents":[{"musicTwoRowItemRenderer":{
              "title":{"runs":[{"text":"Album"}]},
              "navigationEndpoint":{"browseEndpoint":{"browseId":"MPREb"}}
            }}]
          }}
        ]}}}
        """#
        let parsed = try #require(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let shelves = YouTubeMusicShelfParser.songShelves(in: .converted(parsed))
        #expect(shelves.count == 1)
        #expect(shelves[0].title == "Songs")
        #expect(shelves[0].songs.map(\.videoId) == ["s1"])
        // Albums shelf rows aren't songs — filtered out.
        #expect(YouTubeMusicShelfParser.songs(in: .converted(parsed)).count == 1)
    }
}

@Suite("Ytcfg + music search params")
struct YtcfgSearchParamsTests {
    @Test("ytcfg JSON extracted from watch-page HTML")
    func ytcfgExtraction() {
        let html = """
        <html><script>ytcfg.set({
          "XSRF_TOKEN":"tok123","ID_TOKEN":"idt","DATASYNC_ID":"111||",
          "PAGE_BUILD_LABEL":"lbl","PAGE_CL":"42","VISITOR_DATA":"vd",
          "TIME_ZONE":"Asia/Jerusalem","UTC_OFFSET_MINUTES":120
        });</script></html>
        """
        let cfg = YouTubeYtcfg.fromWatchPageHTML(html)
        #expect(cfg?.xsrfToken == "tok123")
        #expect(cfg?.identityToken == "idt")
        #expect(cfg?.dataSyncId == "111||")
        #expect(cfg?.pageBuildLabel == "lbl")
        #expect(cfg?.pageCL == "42")
        #expect(cfg?.visitorData == "vd")
        #expect(cfg?.timeZone == "Asia/Jerusalem")
        #expect(cfg?.utcOffsetMinutes == 120)
        #expect(YouTubeYtcfg.fromWatchPageHTML("<html>no ytcfg</html>") == nil)
    }

    @Test("ytcfg survives braces/strings inside the object")
    func ytcfgNested() {
        let html = #"prefix ytcfg.set({"A":"x\"}y","B":{"C":[1,2,{"D":"}"}]}}); suffix"#
        let cfg = YouTubeYtcfg.fromWatchPageHTML(html)
        #expect(cfg != nil)
    }

    @Test("ytcfg is found past the page's earlier key-value ytcfg.set calls")
    func ytcfgAfterKeyValueCalls() {
        // Shaped like a watch page (Dec 2026): a string-key call comes
        // first, and a later object is JavaScript, not JSON.
        let html = #"""
        <script>ytcfg.set('EMERGENCY_BASE_URL', '\/error_204?t\x3djserror');</script>
        <script>ytcfg.set({"CLIENT_CANARY_STATE":"none","XSRF_FIELD_NAME":"session_token",
          "XSRF_TOKEN":"tok456","PAGE_CL":1035958642});</script>
        <script>ytcfg.set("initialInnerWidth",window.innerWidth);
        ytcfg.set({"CSI_SERVICE_NAME": 'youtube', "TIMING_INFO": {"cver": "2.0"}});</script>
        """#
        let cfg = YouTubeYtcfg.fromWatchPageHTML(html)
        #expect(cfg?.xsrfToken == "tok456")
        #expect(cfg?.pageCL == "1035958642")
        #expect(YouTubeYtcfg.ytcfgJSONObjects(in: html).count == 2)
    }

    @Test("Music search filter params match ytmusicapi fragments")
    func searchParams() {
        #expect(YouTubeMusicSearchFilter.songs.searchParams() == "EgWKAQIIAWoMEA4QChADEAQQCRAF")
        #expect(YouTubeMusicSearchFilter.videos.searchParams(ignoreSpelling: false) == "EgWKAQIQAUICAAFqDBAOEAoQAxAEEAkQBQ==")
        #expect(YouTubeMusicSearchFilter.albums.searchParams().hasPrefix("EgWKAQIY"))
        #expect(YouTubeMusicSearchFilter.artists.searchParams().hasPrefix("EgWKAQIg"))
        #expect(YouTubeMusicSearchFilter.playlists.searchParams().hasPrefix("Eg-KAQw"))
    }
}
