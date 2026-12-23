//
//  YouTubeMusicPlaylistParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func playlistJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

/// A browse response whose first section item is `item`
private func playlistPage(_ item: String) -> [String: Any] {
    playlistJSON(#"""
    { "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": {
      "sectionListRenderer": { "contents": [\#(item)] }
    } } }] } } }
    """#)
}

/// A playlist track row as `fetchPlaylistRows` returns it
private func row(_ videoId: String, length: String) -> [String: Any] {
    playlistJSON(#"""
    { "musicResponsiveListItemRenderer": {
      "playlistItemData": { "videoId": "\#(videoId)", "playlistSetVideoId": "set-\#(videoId)" },
      "fixedColumns": [{ "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [{ "text": "\#(length)" }] } } }],
      "flexColumns": [{ "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Song \#(videoId)" }] } } }]
    } }
    """#)
}

@Suite("YouTube Music playlist parser")
struct YouTubeMusicPlaylistParserTests {
    private func parsed(_ firstPage: [String: Any], rows: [[String: Any]] = []) -> YouTubeMusicPlaylistPage {
        let songs = YouTubeMusicPlaylistParser.songs(inRows: rows.map { JSONNode.converted($0) })
        return YouTubeMusicPlaylistParser.page(firstPage: .converted(firstPage), songs: songs)
    }

    @Test("Responsive header and rows from every page")
    func responsiveHeader() {
        let firstPage = playlistPage(#"""
        { "musicResponsiveHeaderRenderer": {
          "title": { "runs": [{ "text": "Road Trip" }] },
          "description": { "runs": [{ "text": "Songs for driving" }] },
          "straplineTextOne": { "runs": [
            { "text": "Curator", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCcurator" } } }
          ] },
          "secondSubtitle": { "runs": [{ "text": "2 songs" }, { "text": " • " }, { "text": "6 minutes" }] },
          "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "art" }] } } }
        } }
        """#)
        let rows = [row("a", length: "3:00"), row("b", length: "2:30"), ["continuationItemRenderer": [String: Any]()]]
        let page = parsed(firstPage, rows: rows)
        #expect(page.title == "Road Trip")
        #expect(page.descriptionText == "Songs for driving")
        #expect(page.authorName == "Curator")
        #expect(page.authorBrowseId == "UCcurator")
        #expect(page.thumbnailUrl == "art")
        #expect(page.songCount == 2)
        #expect(page.duration == 330)
        #expect(page.songs.map(\.setVideoId) == ["set-a", "set-b"])
        #expect(!page.isEditable)
    }

    @Test("Editable header supplies the inner header, facepile author and editability")
    func editableHeader() {
        let firstPage = playlistPage(#"""
        { "itemSectionRenderer": { "contents": [{ "musicEditablePlaylistDetailHeaderRenderer": {
          "header": { "musicResponsiveHeaderRenderer": {
            "title": { "runs": [{ "text": "Mine" }] },
            "facepile": { "avatarStackViewModel": {
              "text": { "content": "Me" },
              "avatars": [{ "avatarViewModel": { "image": { "sources": [{ "url": "avatar" }] } } }],
              "rendererContext": { "commandContext": { "onTap": { "innertubeCommand": {
                "browseEndpoint": { "browseId": "UCme" }
              } } } }
            } },
            "secondSubtitle": { "runs": [{ "text": "2 songs" }, { "text": " • " }, { "text": "7 minutes" }] }
          } }
        } }] } }
        """#)
        let page = parsed(firstPage)
        #expect(page.title == "Mine")
        #expect(page.authorName == "Me")
        #expect(page.authorBrowseId == "UCme")
        #expect(page.authorAvatarUrl == "avatar")
        #expect(page.songCount == 2)
        #expect(page.duration == 420)
        #expect(page.isEditable)
    }

    @Test("Top-level detail header falls back to the linked subtitle author")
    func subtitleAuthor() {
        let firstPage = playlistJSON(#"""
        { "header": { "musicDetailHeaderRenderer": {
          "title": { "runs": [{ "text": "Mix" }] },
          "subtitle": { "runs": [
            { "text": "Playlist" }, { "text": " • " },
            { "text": "Someone", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCsomeone" } } }
          ] },
          "secondSubtitle": { "runs": [{ "text": "1 hour" }] }
        } } }
        """#)
        let page = parsed(firstPage, rows: [row("c", length: "1:00")])
        #expect(page.authorName == "Someone")
        #expect(page.authorBrowseId == "UCsomeone")
        #expect(page.songCount == 1)
        #expect(page.duration == 60)
    }

    @Test("Grouped counts parse whole and overflowing lengths are rejected without trapping")
    func hostileHeader() {
        func header(_ runs: String) -> [String: Any] {
            playlistPage(#"""
            { "musicResponsiveHeaderRenderer": { "title": { "runs": [{ "text": "Big" }] }, "secondSubtitle": { "runs": [\#(runs)] } } }
            """#)
        }
        let grouped = YouTubeMusicPlaylistParser.page(firstPage: .converted(header(#"{ "text": "1,234 songs" }, { "text": "7 minutes" }"#)))
        #expect(grouped.songCount == 1234)
        #expect(grouped.duration == 420)

        let minutes = YouTubeMusicPlaylistParser.page(firstPage: .converted(header(#"{ "text": "9223372036854775807 minutes" }"#)))
        #expect(minutes.duration == 0)
        let hours = YouTubeMusicPlaylistParser.page(firstPage: .converted(header(#"{ "text": "9223372036854775807 hours" }"#)))
        #expect(hours.duration == 0)
    }

    @Test("An overflowing track sum keeps the header length")
    func overflowingTrackSum() {
        let firstPage = playlistPage(#"""
        { "musicResponsiveHeaderRenderer": { "title": { "runs": [{ "text": "Long" }] }, "secondSubtitle": { "runs": [{ "text": "2 hours" }] } } }
        """#)
        let rows: [[String: Any]] = [
            ["musicResponsiveListItemRenderer": ["videoId": "x", "lengthSeconds": "9223372036854775807"]],
            ["musicResponsiveListItemRenderer": ["videoId": "y", "lengthSeconds": "1"]]
        ]
        let page = parsed(firstPage, rows: rows)
        #expect(page.songs.count == 2)
        #expect(page.duration == 7200)
    }

    @Test("Page without a header keeps defaults")
    func noHeader() {
        let page = YouTubeMusicPlaylistParser.page(firstPage: .empty)
        #expect(page == YouTubeMusicPlaylistPage())
    }

    @Test("A track with no length keeps the header length")
    func missingTrackLength() {
        let firstPage = playlistPage(#"""
        { "musicResponsiveHeaderRenderer": { "title": { "runs": [{ "text": "Mix" }] }, "secondSubtitle": { "runs": [{ "text": "2 hours" }] } } }
        """#)
        let rows: [[String: Any]] = [
            ["musicResponsiveListItemRenderer": ["videoId": "x", "lengthSeconds": "60"]],
            ["musicResponsiveListItemRenderer": ["videoId": "y"]]
        ]
        #expect(parsed(firstPage, rows: rows).duration == 7200)
    }

    @Test("Missing tracks keep the header length")
    func partialTracks() {
        let firstPage = playlistPage(#"""
        { "musicResponsiveHeaderRenderer": { "secondSubtitle": { "runs": [{ "text": "3 songs" }, { "text": " • " }, { "text": "12 minutes" }] } } }
        """#)
        let page = parsed(firstPage, rows: [row("a", length: "3:00"), row("b", length: "4:00")])
        #expect(page.duration == 720)
        #expect(page.songCount == 3)
    }

    @Test("Every unit of a spoken header length counts")
    func compoundLength() {
        #expect(YouTubeMusicPlaylistParser.spokenLength("1 hr 23 mins") == 4980)
        #expect(YouTubeMusicPlaylistParser.spokenLength("6+ hours") == 21600)
        #expect(YouTubeMusicPlaylistParser.spokenLength("1,200 minutes") == 72000)
        #expect(YouTubeMusicPlaylistParser.spokenLength("2 hours, 5 minutes") == 7500)
        #expect(YouTubeMusicPlaylistParser.spokenLength("songs") == nil)
        let page = YouTubeMusicPlaylistParser.page(firstPage: .converted(playlistPage(#"""
        { "musicResponsiveHeaderRenderer": { "secondSubtitle": { "runs": [{ "text": "40 songs" }, { "text": " • " }, { "text": "1 hr 23 mins" }] } } }
        """#)))
        #expect(page.duration == 4980)
    }
}
