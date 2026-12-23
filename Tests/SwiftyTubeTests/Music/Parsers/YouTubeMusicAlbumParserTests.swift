//
//  YouTubeMusicAlbumParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func albumJSON(_ json: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
}

/// An album track row without artwork of its own
private func trackRow(_ videoId: String, title: String, length: String) -> String {
    #"""
    { "musicResponsiveListItemRenderer": {
      "playlistItemData": { "videoId": "\#(videoId)" },
      "fixedColumns": [{ "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [{ "text": "\#(length)" }] } } }],
      "flexColumns": [{ "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "\#(title)" }] } } }]
    } }
    """#
}

@Suite("YouTube Music album parser")
struct YouTubeMusicAlbumParserTests {
    @Test("Two-column page reads the responsive header and secondary track shelf")
    func twoColumnAlbum() {
        let json = albumJSON(#"""
        {
          "contents": { "twoColumnBrowseResultsRenderer": {
            "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
              { "musicResponsiveHeaderRenderer": {
                "title": { "runs": [{ "text": "Great Album" }] },
                "straplineTextOne": { "runs": [
                  { "text": "Band", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCband" } } }
                ] },
                "subtitle": { "runs": [{ "text": "Album" }, { "text": " • " }, { "text": "2021" }] },
                "secondSubtitle": { "runs": [{ "text": "2021" }, { "text": " • " }, { "text": "12 songs" }, { "text": " • " }, { "text": "45:30" }] },
                "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "cover" }] } } }
              } }
            ] } } } }],
            "secondaryContents": { "sectionListRenderer": { "contents": [
              { "musicShelfRenderer": { "contents": [
                \#(trackRow("t1", title: "One", length: "3:00")),
                \#(trackRow("t2", title: "Two", length: "4:00"))
              ] } }
            ] } }
          } },
          "microformat": { "microformatDataRenderer": { "urlCanonical": "https://music.youtube.com/playlist?list=OLAK5uy_album" } }
        }
        """#)
        let page = YouTubeMusicAlbumParser.page(in: .converted(json))
        #expect(page.title == "Great Album")
        #expect(page.artists == [ArtistCredit(name: "Band", browseId: "UCband")])
        #expect(page.year == 2021)
        #expect(page.songCount == 12)
        #expect(page.duration == 2730)
        #expect(page.thumbnailUrl == "cover")
        #expect(page.playlistId == "OLAK5uy_album")
        #expect(page.songs.map(\.videoId) == ["t1", "t2"])
        #expect(page.songs.map(\.thumbnailUrl) == ["cover", "cover"])
    }

    @Test("Tracks without their own credits take the album's artists and title, as a single's page leaves them out")
    func tracksTakeAlbumCredits() {
        let json = albumJSON(#"""
        { "contents": { "twoColumnBrowseResultsRenderer": {
          "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
            { "musicResponsiveHeaderRenderer": {
              "title": { "runs": [{ "text": "protocol (feat. Jades)" }] },
              "straplineTextOne": { "runs": [
                { "text": "Sewerperson", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCsewer" } } }
              ] },
              "subtitle": { "runs": [{ "text": "Single" }, { "text": " • " }, { "text": "2026" }] }
            } }
          ] } } } }],
          "secondaryContents": { "sectionListRenderer": { "contents": [
            { "musicShelfRenderer": { "contents": [
              { "musicResponsiveListItemRenderer": {
                "playlistItemData": { "videoId": "own" },
                "flexColumns": [
                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "protocol (feat. Jades)" }] } } },
                  { "musicResponsiveListItemFlexColumnRenderer": { "text": {} } },
                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "80K plays" }] } } }
                ]
              } },
              { "musicResponsiveListItemRenderer": {
                "playlistItemData": { "videoId": "guest" },
                "flexColumns": [
                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "Remix" }] } } },
                  { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [
                    { "text": "Guest", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCguest" } } }
                  ] } } }
                ]
              } }
            ] } }
          ] } }
        } } }
        """#)
        let songs = YouTubeMusicAlbumParser.page(in: .converted(json)).songs
        #expect(songs.first?.artists == [ArtistCredit(name: "Sewerperson", browseId: "UCsewer")])
        #expect(songs.first?.album == "protocol (feat. Jades)")
        #expect(songs.last?.artists == [ArtistCredit(name: "Guest", browseId: "UCguest")])
        #expect(songs.map(\.title) == ["protocol (feat. Jades)", "Remix"])
    }

    @Test("Legacy page reads the detail header, menu playlist and counts tracks")
    func legacyAlbum() {
        let json = albumJSON(#"""
        {
          "header": { "musicDetailHeaderRenderer": {
            "title": { "runs": [{ "text": "Old Album" }] },
            "subtitle": { "runs": [
              { "text": "Album" }, { "text": " • " },
              { "text": "Singer", "navigationEndpoint": { "browseEndpoint": { "browseId": "UCsinger" } } }, { "text": " • " },
              { "text": "1999" }
            ] },
            "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [{ "url": "old-cover" }] } } },
            "menu": { "menuRenderer": { "items": [
              { "menuNavigationItemRenderer": { "navigationEndpoint": { "watchEndpoint": { "playlistId": "OLAK5uy_old" } } } }
            ] } }
          } },
          "contents": { "singleColumnBrowseResultsRenderer": { "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": {
            "contents": [{ "musicPlaylistShelfRenderer": { "contents": [\#(trackRow("o1", title: "First", length: "2:00"))] } }]
          } } } }] } }
        }
        """#)
        let page = YouTubeMusicAlbumParser.page(in: .converted(json))
        #expect(page.title == "Old Album")
        #expect(page.artists == [ArtistCredit(name: "Singer", browseId: "UCsinger")])
        #expect(page.year == nil)
        #expect(page.thumbnailUrl == "old-cover")
        #expect(page.playlistId == "OLAK5uy_old")
        #expect(page.songCount == 1)
        #expect(page.songs.first?.title == "First")
        #expect(page.songs.first?.duration == 120)
        #expect(page.songs.first?.thumbnailUrl == "old-cover")
    }

    @Test("Music shelf rows nested in its contents renderer are read")
    func nestedMusicShelf() {
        let json = albumJSON(#"""
        {
          "contents": { "twoColumnBrowseResultsRenderer": {
            "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
              { "musicResponsiveHeaderRenderer": {
                "title": { "runs": [{ "text": "Nested" }] },
                "secondSubtitle": { "runs": [{ "text": "1,234 songs" }] }
              } }
            ] } } } }],
            "secondaryContents": { "sectionListRenderer": { "contents": [
              { "musicShelfRenderer": { "content": { "musicShelfContentsRenderer": { "contents": [
                \#(trackRow("n1", title: "One", length: "3:00")),
                \#(trackRow("n2", title: "Two", length: "4:00"))
              ] } } } }
            ] } }
          } }
        }
        """#)
        let page = YouTubeMusicAlbumParser.page(in: .converted(json))
        #expect(page.songs.map(\.videoId) == ["n1", "n2"])
        #expect(page.songCount == 1234)
    }

    @Test("Header numbers keep their digit groups and reject overflow")
    func firstNumber() {
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "12 songs") == 12)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "1,234 songs") == 1234)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "1.234 Titel") == 1234)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "1\u{202F}234 titres") == 1234)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "1 234 titres") == 1234)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "6+ hours") == 6)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "12, 3 songs") == 12)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "songs") == nil)
        #expect(YouTubeMusicAlbumParser.firstNumber(in: "99999999999999999999 songs") == nil)
    }

    @Test("Page without a header has no title and no tracks")
    func emptyPage() {
        let page = YouTubeMusicAlbumParser.page(in: .empty)
        #expect(page.title == nil)
        #expect(page.songs.isEmpty)
        #expect(page.songCount == 0)
    }

    @Test("Shelves inside an item section are read")
    func itemSectionShelf() {
        let json = albumJSON(#"""
        {
          "contents": { "twoColumnBrowseResultsRenderer": {
            "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
              { "musicResponsiveHeaderRenderer": { "title": { "runs": [{ "text": "Wrapped" }] } } }
            ] } } } }],
            "secondaryContents": { "sectionListRenderer": { "contents": [
              { "itemSectionRenderer": { "contents": [
                { "musicShelfRenderer": { "contents": [\#(trackRow("w1", title: "One", length: "3:00"))] } },
                { "musicPlaylistShelfRenderer": { "contents": [\#(trackRow("w2", title: "Two", length: "4:00"))] } }
              ] } }
            ] } }
          } }
        }
        """#)
        #expect(YouTubeMusicAlbumParser.page(in: .converted(json)).songs.map(\.videoId) == ["w1", "w2"])
    }
}
