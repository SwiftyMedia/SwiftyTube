//
//  YouTubeMusicItemParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func itemJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

/// A two-row card pointing at a browse page of `pageType`
private func card(browseId: String, pageType: String, subtitle: String = #"{"runs": [{"text": "Owner"}]}"#) -> [String: Any] {
    itemJSON(#"""
    {
      "title": { "runs": [{ "text": "Card" }] },
      "subtitle": \#(subtitle),
      "thumbnailRenderer": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "small" }, { "url": "large" }] } } },
      "navigationEndpoint": { "browseEndpoint": {
        "browseId": "\#(browseId)",
        "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "\#(pageType)" } }
      } }
    }
    """#)
}

@Suite("YouTube Music item parser")
struct YouTubeMusicItemParserTests {
    @Test("List row yields song with credits, album column, stats and entry id")
    func listRowSong() throws {
        let row = itemJSON(#"""
        {
          "playlistItemData": { "videoId": "v1", "playlistSetVideoId": "set1" },
          "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "t-small" }, { "url": "t-large" }] } } },
          "badges": [{ "musicInlineBadgeRenderer": { "icon": { "iconType": "MUSIC_EXPLICIT_BADGE" } } }],
          "fixedColumns": [{ "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [{ "text": "3:25" }] } } }],
          "navigationEndpoint": { "watchEndpoint": {
            "videoId": "v1", "playlistId": "PL1",
            "watchEndpointMusicSupportedConfigs": { "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_ATV" } }
          } },
          "flexColumns": [
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Song" }] } } },
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
              { "text": "Song" }, { "text": " • " },
              { "text": "Artist A", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCa" } } },
              { "text": " & " },
              { "text": "Artist B - Topic" }, { "text": " • " },
              { "text": "1.2M views" }, { "text": " • " }, { "text": "2019" }
            ] } } },
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
              { "text": "The Album", "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_1" } } }
            ] } } }
          ]
        }
        """#)
        let song = try #require(YouTubeMusicItemParser.song(.converted(row)))
        #expect(song.videoId == "v1")
        #expect(song.title == "Song")
        #expect(song.artists == [ArtistCredit(name: "Artist A", browseId: "UCa"), ArtistCredit(name: "Artist B", browseId: nil)])
        #expect(song.album == "The Album")
        #expect(song.albumId == "MPREb_1")
        #expect(song.duration == 205)
        #expect(song.thumbnailUrl == "t-large")
        #expect(song.isExplicit)
        #expect(song.playlistId == "PL1")
        #expect(song.viewCount == 1_200_000)
        #expect(song.year == 2019)
        #expect(!song.isVideo)
        #expect(song.musicVideoType == "MUSIC_VIDEO_TYPE_ATV")
        #expect(song.setVideoId == "set1")
    }

    @Test("Subtitle credits skip the leading type label and flag videos")
    func listRowVideo() throws {
        let row = itemJSON(#"""
        { "videoId": "v2",
          "fixedColumns": [{ "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [{ "text": "4:01" }] } } }],
          "flexColumns": [
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Track" }] } } },
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
              { "text": "Video" }, { "text": " • " }, { "text": "Singer" }
            ] } } }
          ]
        }
        """#)
        let song = try #require(YouTubeMusicItemParser.song(.converted(row)))
        #expect(song.artists.map(\.name) == ["Singer"])
        #expect(song.album == nil)
        #expect(song.duration == 241)
        #expect(song.isVideo)
        #expect(song.thumbnailUrl == nil)
    }

    @Test("Watch-only card is a song with album link and credits from the subtitle")
    func twoRowSong() throws {
        let renderer = itemJSON(#"""
        {
          "title": { "runs": [{ "text": "Single" }] },
          "subtitle": { "runs": [
            { "text": "Song" }, { "text": " • " },
            { "text": "Band", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCband" } } }, { "text": " • " },
            { "text": "LP", "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_lp" } } }
          ] },
          "thumbnailRenderer": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "art" }] } } },
          "navigationEndpoint": { "watchEndpoint": { "videoId": "w1" } }
        }
        """#)
        let item = try #require(YouTubeMusicItemParser.twoRowItem(.converted(renderer)))
        guard case .song(let song) = item else {
            Issue.record("Expected a song, got \(item)")
            return
        }
        #expect(song.videoId == "w1")
        #expect(song.title == "Single")
        #expect(song.artists == [ArtistCredit(name: "Band", browseId: "UCband")])
        #expect(song.album == "LP")
        #expect(song.albumId == "MPREb_lp")
        #expect(song.thumbnailUrl == "art")
    }

    @Test("Cards are typed by their browse page type")
    func cardTypes() {
        let album = YouTubeMusicItemParser.twoRowItem(.converted(card(browseId: "MPREb_a", pageType: "MUSIC_PAGE_TYPE_ALBUM")))
        #expect(album == .album(YouTubeMusicAlbum(
            browseId: "MPREb_a",
            title: "Card",
            artists: [ArtistCredit(name: "Owner", browseId: nil)],
            thumbnailUrl: "large"
        )))
        let artist = YouTubeMusicItemParser.twoRowItem(.converted(card(browseId: "UCx", pageType: "MUSIC_PAGE_TYPE_ARTIST")))
        #expect(artist == .artist(YouTubeMusicArtist(browseId: "UCx", name: "Card", thumbnailUrl: "large")))
        let playlist = YouTubeMusicItemParser.twoRowItem(.converted(card(browseId: "VLPL1", pageType: "MUSIC_PAGE_TYPE_PLAYLIST")))
        #expect(playlist == .playlist(YouTubeMusicPlaylist(browseId: "VLPL1", title: "Card", author: "Owner", thumbnailUrl: "large")))
        let podcast = YouTubeMusicItemParser.twoRowItem(.converted(card(browseId: "MPSP1", pageType: "MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE")))
        #expect(podcast == .podcast(YouTubeMusicPodcast(browseId: "MPSP1", title: "Card", thumbnailUrl: "large")))
        #expect(YouTubeMusicItemParser.twoRowItem(.converted(card(browseId: "X", pageType: "MUSIC_PAGE_TYPE_UNKNOWN"))) == nil)
    }

    @Test("Album card credits artists and year from its subtitle, skipping the release type")
    func albumCardCredits() throws {
        let subtitle = #"""
        { "runs": [
          { "text": "Single" }, { "text": " • " },
          { "text": "Band", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCband" } } }, { "text": " & " },
          { "text": "Guest" }, { "text": " • " }, { "text": "2023" }
        ] }
        """#
        let single = card(browseId: "MPREb_s", pageType: "MUSIC_PAGE_TYPE_ALBUM", subtitle: subtitle)
        let item = try #require(YouTubeMusicItemParser.twoRowItem(.converted(single)))
        guard case .album(let album) = item else {
            Issue.record("Expected an album, got \(item)")
            return
        }
        #expect(album.artists == [ArtistCredit(name: "Band", browseId: "UCband"), ArtistCredit(name: "Guest", browseId: nil)])
        #expect(album.year == 2023)
    }

    @Test("Episode list row falls back to its flex title and music thumbnail")
    func episodeListRowFallbacks() throws {
        let row = itemJSON(#"""
        {
          "videoId": "e2",
          "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "e-small" }, { "url": "e-large" }] } } },
          "flexColumns": [
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Flex Title" }] } } }
          ]
        }
        """#)
        let episode = try #require(YouTubeMusicItemParser.episode(.converted(row)))
        #expect(episode.title == "Flex Title")
        #expect(episode.thumbnailUrl == "e-large")

        // A top-level title and card art still win
        var cardRow = row
        cardRow["title"] = ["runs": [["text": "Top Title"]]]
        cardRow["thumbnailRenderer"] = ["musicThumbnailRenderer": ["thumbnail": ["thumbnails": [["url": "card-art"]]]]]
        let carded = try #require(YouTubeMusicItemParser.episode(.converted(cardRow)))
        #expect(carded.title == "Top Title")
        #expect(carded.thumbnailUrl == "card-art")
    }

    @Test("A spoken length before the date in an episode row is a length, not the date")
    func episodeSpokenLength() throws {
        let row = itemJSON(#"""
        {
          "videoId": "e3",
          "title": { "runs": [{ "text": "Episode Three" }] },
          "flexColumns": [
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Episode Three" }] } } },
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
              { "text": "1 hr" }, { "text": " • " }, { "text": "Mar 3, 2026" }, { "text": " • " }, { "text": "2 hours ago" }
            ] } } }
          ]
        }
        """#)
        let episode = try #require(YouTubeMusicItemParser.episode(.converted(row)))
        #expect(episode.duration == 3600)
        #expect(episode.publishDate == "Mar 3, 2026")
    }

    @Test("Episode row reads views and date from its subtitle")
    func episodeRow() throws {
        let row = itemJSON(#"""
        {
          "videoId": "e1",
          "title": { "runs": [{ "text": "Episode One" }] },
          "description": { "runs": [{ "text": "About it" }] },
          "playbackProgress": { "musicPlaybackProgressRenderer": { "durationText": { "runs": [{ "text": "1 hr 2 min" }] } } },
          "flexColumns": [
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Episode One" }] } } },
            { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
              { "text": "Mar 3, 2026" }, { "text": " • " }, { "text": "12K views" }
            ] } } }
          ]
        }
        """#)
        let episode = try #require(YouTubeMusicItemParser.episode(.converted(row)))
        #expect(episode.title == "Episode One")
        #expect(episode.duration == 3720)
        #expect(episode.publishDate == "Mar 3, 2026")
        #expect(episode.viewsText == "12K views")
        #expect(episode.descriptionText == "About it")
    }

    @Test("Shelf contents keep cards and song rows and drop other shapes")
    func itemsInContents() {
        let contents: [[String: Any]] = [
            ["musicTwoRowItemRenderer": card(browseId: "UCx", pageType: "MUSIC_PAGE_TYPE_ARTIST")],
            ["musicResponsiveListItemRenderer": ["videoId": "v3", "flexColumns": [[String: Any]]()]],
            ["musicResponsiveListItemRenderer": ["flexColumns": [[String: Any]]()]],
            ["messageRenderer": [String: Any]()]
        ]
        let items = YouTubeMusicItemParser.items(in: contents.map { JSONNode.converted($0) })
        #expect(items.count == 2)
        guard case .song(let song) = items.last else {
            Issue.record("Expected a song row last")
            return
        }
        #expect(song.videoId == "v3")
        #expect(song.title == "Unknown")
    }

    @Test("List row credits: album links and second artists are never mixed up")
    func listRowCredits() throws {
        func song(_ subtitleRuns: String, title: String = #"{ "text": "Track" }"#) throws -> YouTubeMusicSong {
            try #require(YouTubeMusicItemParser.song(.converted(itemJSON(#"""
            { "videoId": "r1", "flexColumns": [
              { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [\#(title)] } } },
              { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [\#(subtitleRuns)] } } }
            ] }
            """#))))
        }
        let linked = try song(#"""
        { "text": "Band", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCband" } } }, { "text": " • " },
        { "text": "LP", "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_lp" } } }
        """#)
        #expect(linked.artists == [ArtistCredit(name: "Band", browseId: "UCband")])
        #expect(linked.album == "LP")
        #expect(linked.albumId == "MPREb_lp")

        let duo = try song(#"{ "text": "Song" }, { "text": " • " }, { "text": "Artist A" }, { "text": " & " }, { "text": "Artist B" }"#)
        #expect(duo.artists.map(\.name) == ["Artist A", "Artist B"])
        #expect(duo.album == nil)

        let plain = try song(#"{ "text": "Singer" }, { "text": " • " }, { "text": "Record" }, { "text": " • " }, { "text": "3:21" }"#)
        #expect(plain.artists.map(\.name) == ["Singer"])
        #expect(plain.album == "Record")

        let video = try song(#"{ "text": "Video" }, { "text": " • " }, { "text": "Singer" }, { "text": " • " }, { "text": "12M views" }"#)
        #expect(video.album == nil)

        let split = try song(#"{ "text": "Singer" }"#, title: #"{ "text": "Part " }, { "text": "Two" }"#)
        #expect(split.title == "Part Two")
    }
}
