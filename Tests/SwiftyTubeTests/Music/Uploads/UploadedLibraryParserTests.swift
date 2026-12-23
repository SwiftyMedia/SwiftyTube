//
//  UploadedLibraryParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

// MARK: - Fixtures

enum UploadFixtures {
    static func run(_ text: String, browseId: String? = nil) -> [String: Any] {
        var run: [String: Any] = ["text": text]
        if let browseId { run["navigationEndpoint"] = ["browseEndpoint": ["browseId": browseId]] }
        return run
    }

    static func flex(_ runs: [[String: Any]]) -> [String: Any] {
        ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": runs]]]
    }

    static func thumbnail(_ url: String) -> [String: Any] {
        ["musicThumbnailRenderer": ["thumbnail": ["thumbnails": [["url": "\(url)=w60"], ["url": "\(url)=w120"]]]]]
    }

    // An uploaded song row shaped like music.youtube.com's: queue-add and delete live in the menu
    // swiftlint:disable:next function_parameter_count
    static func songRow(videoId: String, entityId: String, title: String, artist: String, album: String, duration: String) -> [String: Any] {
        let deleteItem: [String: Any] = ["menuNavigationItemRenderer": [
            "navigationEndpoint": ["confirmDialogEndpoint": ["content": ["confirmDialogRenderer": [
                "confirmButton": ["buttonRenderer": ["command": [
                    "musicDeletePrivatelyOwnedEntityCommand": ["entityId": entityId]
                ]]]
            ]]]]
        ]]
        let queueItem: [String: Any] = ["menuServiceItemRenderer": [
            "serviceEndpoint": ["queueAddEndpoint": ["queueTarget": ["videoId": videoId]]]
        ]]
        return ["musicResponsiveListItemRenderer": [
            "flexColumns": [
                flex([run(title)]),
                flex([run(artist, browseId: "FEmusic_library_privately_owned_artist_detailb_po_\(artist)")]),
                flex([run(album, browseId: "FEmusic_library_privately_owned_release_detailb_po_\(album)")])
            ],
            "fixedColumns": [["musicResponsiveListItemFixedColumnRenderer": ["text": ["runs": [run(duration)]]]]],
            "thumbnail": thumbnail("https://lh3.googleusercontent.com/\(videoId)"),
            "menu": ["menuRenderer": [
                "items": [queueItem, deleteItem],
                "topLevelButtons": [["likeButtonRenderer": ["likeStatus": "INDIFFERENT"]]]
            ]]
        ]]
    }

    /// The "Shuffle all" row at the top of the songs list: a play endpoint and no menu
    static let shuffleRow: [String: Any] = ["musicResponsiveListItemRenderer": [
        "flexColumns": [flex([run("Shuffle all")])],
        "navigationEndpoint": ["watchPlaylistEndpoint": ["playlistId": "MLPT"]]
    ]]

    static func songsPage(_ rows: [[String: Any]], continuation: String?) -> [String: Any] {
        var shelf: [String: Any] = ["contents": rows]
        if let continuation {
            shelf["continuations"] = [["nextContinuationData": ["continuation": continuation]]]
        }
        return browsePage(sections: [["itemSectionRenderer": ["contents": [["musicShelfRenderer": shelf]]]]])
    }

    /// A single-column browse response with these sections in its first tab
    static func browsePage(sections: [[String: Any]]) -> [String: Any] {
        let sectionList: [String: Any] = ["sectionListRenderer": ["contents": sections]]
        let tab: [String: Any] = ["tabRenderer": ["content": sectionList]]
        return ["contents": ["singleColumnBrowseResultsRenderer": ["tabs": [tab]]]]
    }

    static func songsContinuation(_ rows: [[String: Any]], continuation: String?) -> [String: Any] {
        var shelf: [String: Any] = ["contents": rows]
        if let continuation {
            shelf["continuations"] = [["nextContinuationData": ["continuation": continuation]]]
        }
        return ["continuationContents": ["musicShelfContinuation": shelf]]
    }
}

@Suite("Uploaded library parser")
struct UploadedLibraryParserTests {
    @Test("Song rows give video id, delete id, credits, length and art; the shuffle row is skipped")
    func songRows() throws {
        let page = UploadFixtures.songsPage([
            UploadFixtures.shuffleRow,
            UploadFixtures.songRow(videoId: "vid1", entityId: "t_po_one", title: "First", artist: "Me", album: "Demos", duration: "3:05"),
            UploadFixtures.songRow(videoId: "vid2", entityId: "t_po_two", title: "Second", artist: "Me", album: "Demos", duration: "1:02:03")
        ], continuation: "next-page")

        let songs = UploadedLibraryParser.songs(in: .converted(page))

        #expect(songs.map(\.videoId) == ["vid1", "vid2"])
        let first = try #require(songs.first)
        #expect(first.entityId == "t_po_one")
        #expect(first.title == "First")
        #expect(first.artists == ["Me"])
        #expect(first.album == "Demos")
        #expect(first.duration == 185)
        #expect(first.thumbnailUrl == "https://lh3.googleusercontent.com/vid1=w120")
        #expect(songs[1].duration == 3723)
        #expect(UploadedLibraryParser.continuationToken(in: .converted(page)) == "next-page")
    }

    @Test("Continuation pages parse in both the shelf and the appended-items shapes")
    func continuations() {
        let row = UploadFixtures.songRow(videoId: "vid3", entityId: "t_po_3", title: "Third", artist: "Me", album: "Demos", duration: "2:00")
        let shelf = UploadFixtures.songsContinuation([row], continuation: nil)
        #expect(UploadedLibraryParser.songs(in: .converted(shelf)).map(\.videoId) == ["vid3"])
        #expect(UploadedLibraryParser.continuationToken(in: .converted(shelf)) == nil)

        let appended: [String: Any] = ["onResponseReceivedActions": [["appendContinuationItemsAction": ["continuationItems": [
            row,
            ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "page-3"]]]]
        ]]]]]
        #expect(UploadedLibraryParser.songs(in: .converted(appended)).map(\.videoId) == ["vid3"])
        #expect(UploadedLibraryParser.continuationToken(in: .converted(appended)) == "page-3")
    }

    @Test("A page without uploads parses to nothing")
    func emptyPage() {
        let message: [String: Any] = ["messageRenderer": [String: Any]()]
        let page = UploadFixtures.browsePage(sections: [["itemSectionRenderer": ["contents": [message]]]])
        #expect(UploadedLibraryParser.songs(in: .converted(page)).isEmpty)
        #expect(UploadedLibraryParser.continuationToken(in: .converted(page)) == nil)
    }
}
