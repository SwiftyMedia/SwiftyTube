//
//  RecapPlaylistTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 21/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers each browse from a queue per browse id or page token, and counts the requests for each
private final class ScriptedBrowse: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var queues: [String: [[String: Any]]] = [:]
    nonisolated(unsafe) private static var asked: [String: Int] = [:]

    /// Pages served in turn for `browseId`; the last one repeats
    static func script(_ browseId: String, _ pages: [[String: Any]]) {
        lock.withLock {
            queues[browseId] = pages
            asked[browseId] = 0
        }
    }

    static func requests(for browseId: String) -> Int { lock.withLock { asked[browseId] ?? 0 } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let body = (try? JSONSerialization.jsonObject(with: Self.bodyData(of: request))) as? [String: Any]
        let page: [String: Any] = Self.lock.withLock {
            guard let browseId = (body?["browseId"] ?? body?["continuation"]) as? String else { return [:] }
            Self.asked[browseId, default: 0] += 1
            guard var queue = Self.queues[browseId], !queue.isEmpty else { return [:] }
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            Self.queues[browseId] = queue
            return next
        }
        let data = (try? JSONSerialization.data(withJSONObject: page)) ?? Data("{}".utf8)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: data)
        client.urlProtocolDidFinishLoading(self)
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

private func json(_ text: String) -> [String: Any] {
    // swiftlint:disable:next force_try force_cast
    try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
}

/// A Recap track row as YouTube Music sends it (December 2026), ids made up
private func recapRow(_ videoId: String, playlistId: String, title: String, artist: String, length: String) -> String {
    #"""
    { "musicResponsiveListItemRenderer": {
      "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [
        { "url": "https://yt3.googleusercontent.com/\#(videoId)=w60-h60-l90-rj", "width": 60, "height": 60 }
      ] } } },
      "overlay": { "musicItemThumbnailOverlayRenderer": { "content": { "musicPlayButtonRenderer": {
        "playNavigationEndpoint": { "watchEndpoint": {
          "videoId": "\#(videoId)", "playlistId": "\#(playlistId)", "playlistSetVideoId": "SET\#(videoId)",
          "watchEndpointMusicSupportedConfigs": { "watchEndpointMusicConfig": { "musicVideoType": "MUSIC_VIDEO_TYPE_ATV" } }
        } }
      } } } },
      "flexColumns": [
        { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "\#(title)",
          "navigationEndpoint": { "watchEndpoint": { "videoId": "\#(videoId)", "playlistId": "\#(playlistId)", "playerParams": "sAgC" } }
        }] } } },
        { "musicResponsiveListItemFlexColumnRenderer": { "text": { "runs": [{ "text": "\#(artist)",
          "navigationEndpoint": { "browseEndpoint": { "browseId": "UC\#(videoId)",
            "browseEndpointContextSupportedConfigs": { "browseEndpointContextMusicConfig": { "pageType": "MUSIC_PAGE_TYPE_ARTIST" } } } }
        }] } } },
        { "musicResponsiveListItemFlexColumnRenderer": { "text": {} } }
      ],
      "fixedColumns": [{ "musicResponsiveListItemFixedColumnRenderer": { "text": { "runs": [{ "text": "\#(length)" }] } } }],
      "playlistItemData": { "playlistSetVideoId": "SET\#(videoId)", "videoId": "\#(videoId)" }
    } }
    """#
}

/// A Recap playlist page: editable header in the tab, tracks in the secondary shelf, as music.youtube.com serves it
private func recapPage(playlistId: String, listed: String? = "100 songs", rows: [String]) -> [String: Any] {
    let secondSubtitle = listed.map {
        #", "secondSubtitle": { "runs": [{ "text": "\#($0)" }, { "text": " • " }, { "text": "6 hours, 21 minutes" }] }"#
    } ?? ""
    return json(#"""
    { "contents": { "twoColumnBrowseResultsRenderer": {
      "tabs": [{ "tabRenderer": { "content": { "sectionListRenderer": { "contents": [
        { "musicEditablePlaylistDetailHeaderRenderer": {
          "header": { "musicResponsiveHeaderRenderer": {
            "thumbnail": { "musicThumbnailRenderer": { "thumbnail": { "thumbnails": [
              { "url": "https://www.gstatic.com/music/listening_review/YEARLY_REVIEW_2026_544x544.png", "width": 544, "height": 544 }
            ] } } },
            "title": { "runs": [{ "text": "2026 Recap" }] },
            "subtitle": { "runs": [{ "text": "Playlist" }, { "text": " • " }, { "text": "Private" }, { "text": " • " }, { "text": "2026" }] }
            \#(secondSubtitle)
          } },
          "playlistId": "\#(playlistId)"
        } }
      ], "targetId": "VL\#(playlistId)_header" } } } }],
      "secondaryContents": { "sectionListRenderer": { "contents": [
        { "musicPlaylistShelfRenderer": {
          "playlistId": "\#(playlistId)",
          "contents": [\#(rows.joined(separator: ","))],
          "collapsedItemCount": \#(rows.count),
          "contentsMultiSelectable": true,
          "targetId": "\#(playlistId)"
        } }
      ], "targetId": "VL\#(playlistId)" } }
    } } }
    """#)
}

@Suite("Recap playlists")
struct RecapPlaylistTests {
    private func service() -> PlaylistDetailService {
        let client = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [ScriptedBrowse.self]
        )
        return PlaylistDetailService(client: client, store: MockSyncStore())
    }

    private func rows(_ playlistId: String) -> [String] {
        [
            recapRow("recapSong1", playlistId: playlistId, title: "First", artist: "Artist One", length: "3:40"),
            recapRow("recapSong2", playlistId: playlistId, title: "Second", artist: "Artist Two", length: "4:22")
        ]
    }

    @Test("A Recap page opened by its VL id parses its header and every track")
    func recapPageParses() async throws {
        let playlistId = "LRYRrecapParses"
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, rows: rows(playlistId))])

        let page = try await service().playlistPage(playlistId: "VL\(playlistId)")

        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 1)
        #expect(ScriptedBrowse.requests(for: "VLVL\(playlistId)") == 0)
        #expect(page.title == "2026 Recap")
        #expect(page.songCount == 100)
        #expect(page.isEditable)
        #expect(page.songs.map(\.videoId) == ["recapSong1", "recapSong2"])
        #expect(page.songs.map(\.setVideoId) == ["SETrecapSong1", "SETrecapSong2"])
        #expect(page.songs.first?.artists.map(\.name) == ["Artist One"])
        #expect(page.songs.map(\.duration) == [220, 262])
    }

    @Test("playlistPage reads every page's songs, each page as it arrives")
    func playlistPageReadsEveryPage() async throws {
        let playlistId = "LRYRpaged"
        let marker = #"{"continuationItemRenderer": {"continuationEndpoint": {"continuationCommand": {"token": "\#(playlistId)-2"}}}}"#
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, rows: rows(playlistId) + [marker])])
        let more = recapRow("recapSong3", playlistId: playlistId, title: "Third", artist: "Artist One", length: "1:00")
        ScriptedBrowse.script("\(playlistId)-2", [
            json(#"{"onResponseReceivedActions": [{"appendContinuationItemsAction": {"continuationItems": [\#(more)]}}]}"#)
        ])

        var arrivals: [[String]] = []
        let page = try await service().playlistPage(playlistId: playlistId) { arrivals.append($0.map(\.videoId)) }

        #expect(arrivals == [["recapSong1", "recapSong2"], ["recapSong3"]])
        #expect(page.songs.map(\.videoId) == ["recapSong1", "recapSong2", "recapSong3"])
        #expect(page.songs.map(\.setVideoId) == ["SETrecapSong1", "SETrecapSong2", "SETrecapSong3"])
        #expect(page.title == "2026 Recap")
        #expect(page.songCount == 100)
    }

    @Test("A bare Recap id is browsed with a single VL prefix")
    func bareIdGetsOnePrefix() async throws {
        let playlistId = "LRYRbareId"
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, rows: rows(playlistId))])

        let songs = try await service().playlistPage(playlistId: playlistId).songs

        #expect(songs.count == 2)
        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 1)
    }

    @Test("A header listing songs over an empty shelf is fetched once more")
    func emptyShelfIsRetried() async throws {
        let playlistId = "LRYRretried"
        ScriptedBrowse.script("VL\(playlistId)", [
            recapPage(playlistId: playlistId, rows: []),
            recapPage(playlistId: playlistId, rows: rows(playlistId))
        ])

        let songs = try await service().playlistPage(playlistId: playlistId).songs

        #expect(songs.count == 2)
        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 2)
    }

    @Test("A header listing songs over an empty shelf twice throws instead of returning nothing")
    func emptyShelfTwiceThrows() async {
        let playlistId = "LRYRstillEmpty"
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, rows: [])])

        await #expect(throws: InnerTubeError.self) {
            _ = try await service().playlistPage(playlistId: playlistId)
        }
        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 2)
    }

    @Test("Rows without any video id count as missing too")
    func rowsWithoutVideoIdsAreMissing() async {
        let playlistId = "LRYRnoVideoIds"
        let idless = #"{ "musicResponsiveListItemRenderer": { "flexColumns": [] } }"#
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, rows: [idless])])

        await #expect(throws: InnerTubeError.self) {
            _ = try await service().playlistPage(playlistId: playlistId)
        }
        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 2)
    }

    @Test("A playlist whose header lists no songs comes back empty without a retry")
    func trulyEmptyPlaylist() async throws {
        let playlistId = "PLtrulyEmpty"
        ScriptedBrowse.script("VL\(playlistId)", [recapPage(playlistId: playlistId, listed: nil, rows: [])])

        let songs = try await service().playlistPage(playlistId: playlistId).songs

        #expect(songs.isEmpty)
        #expect(ScriptedBrowse.requests(for: "VL\(playlistId)") == 1)
    }

    @Test("Header song count reads the second subtitle")
    func headerSongCount() {
        let listed = recapPage(playlistId: "LRYRcount", rows: [])
        let unlisted = recapPage(playlistId: "LRYRcount", listed: nil, rows: [])
        #expect(YouTubeMusicPlaylistParser.headerSongCount(in: .converted(listed)) == 100)
        #expect(YouTubeMusicPlaylistParser.headerSongCount(in: .converted(unlisted)) == nil)
        #expect(YouTubeMusicPlaylistParser.headerSongCount(in: .empty) == nil)
    }
}
