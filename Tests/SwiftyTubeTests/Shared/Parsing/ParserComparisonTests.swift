//
//  ParserComparisonTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private let folder: URL = {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { root.deleteLastPathComponent() }
    return root.appendingPathComponent(".live-tests")
}()

private let savedPages: [URL] = {
    let pages = folder.appendingPathComponent("pages")
    let files = try? FileManager.default.contentsOfDirectory(at: pages, includingPropertiesForKeys: nil)
    return (files ?? []).filter { $0.pathExtension == "json" }
}()

/// Whether a change altered what the parsers read from real pages; skipped until `.live-tests/pages` has some.
/// The first run saves its answers in `.live-tests/results`. Delete a file there to accept a change
@Suite("Parser comparison", .enabled(if: !savedPages.isEmpty))
struct ParserComparisonTests {
    /// Add a parser here before changing it, and run this once to save its answers
    private func answers(for page: JSONNode) async -> [String: String] {
        let music = musicPageAnswers(page).merging(musicListAnswers(page)) { old, _ in old }
        return feedAnswers(page).merging(pageAnswers(page)) { old, _ in old }.merging(music) { old, _ in old }
            .merging(await musicPlaylistAnswers(page)) { old, _ in old }
    }

    private func musicPageAnswers(_ page: JSONNode) -> [String: String] {
        [
            "musicHome": text(YouTubeMusicHomeParser.page(in: page)),
            "musicHomeMore": text(YouTubeMusicHomeParser.continuation(in: page)),
            "musicExplore": "\(YouTubeMusicExploreParser.sections(in: page))",
            "musicAlbum": "\(YouTubeMusicAlbumParser.page(in: page))",
            "musicBiography": YouTubeMusicArtistParser.biography(in: page) ?? "none",
            "musicPodcast": "\(YouTubeMusicPodcastParser.page(in: page))",
            "musicHistory": "\(YouTubeMusicHistoryParser.page(in: page))",
            "musicQueue": "\(YouTubeMusicQueueParser.queue(in: page))",
            "musicSuggestions": "\(YouTubeMusicSearchParser.suggestions(in: page))",
            "musicWatch": text(YouTubeMusicWatchParser.watch(in: page)),
            "lyricsId": YouTubeMusicLyricsParser.lyricsBrowseId(in: page) ?? "none",
            "plainLyrics": text(YouTubeMusicLyricsParser.plainLyrics(in: page)),
            "appLyrics": text(YouTubeMusicLyricsParser.appLyrics(in: page))
        ]
    }

    private func musicListAnswers(_ page: JSONNode) -> [String: String] {
        [
            "musicShelves": "\(YouTubeMusicShelfParser.songShelves(in: page))",
            "musicSongItems": "\(YouTubeMusicShelfParser.songItems(in: page).compactMap(LibraryBrowseParser.parseSong))",
            "librarySongs": "\(LibraryBrowseParser.parseSongs(from: page))",
            "libraryAlbums": "\(LibraryBrowseParser.parseAlbums(from: page))",
            "libraryArtists": "\(LibraryBrowseParser.parseArtists(from: page))",
            "libraryPlaylists": "\(LibraryBrowseParser.parsePlaylists(from: page))",
            "libraryPodcasts": "\(LibraryBrowseParser.parsePodcasts(from: page))",
            "libraryNext": LibraryBrowseParser.extractContinuationToken(from: page) ?? "none",
            "communityPlaylists": "\(LibraryBrowseParser.extractCommunityPlaylists(from: page))",
            "uploads": "\(UploadedLibraryParser.songs(in: page))",
            "uploadsNext": UploadedLibraryParser.continuationToken(in: page) ?? "none",
            "charts": "\(RegionalCharts.playlistEntries(in: page))",
            "podcastPlaylist": MutationService.podcastPlaylistId(in: page) ?? "none",
            "account": text(BrowseLens.signedInAccount(page))
        ]
    }

    private func musicPlaylistAnswers(_ page: JSONNode) async -> [String: String] {
        let service = PlaylistDetailService(client: InnerTubeClient(config: .music), store: MockSyncStore())
        let rows = await service.extractPlaylistItems(from: page)
        return [
            "musicPlaylist": "\(YouTubeMusicPlaylistParser.page(firstPage: page, songs: YouTubeMusicPlaylistParser.songs(inRows: rows ?? [])))",
            "musicPlaylistRows": "\(rows?.count ?? -1)",
            "musicPlaylistNext": await service.extractPlaylistContinuation(from: page) ?? "none",
            "musicPlaylistCount": "\(YouTubeMusicPlaylistParser.headerSongCount(in: page) ?? -1)"
        ]
    }

    private func text(_ value: Any?) -> String { value.map { "\($0)" } ?? "none" }

    private func pageAnswers(_ page: JSONNode) -> [String: String] {
        let comments = CommentsParser.parseCommentsPage(page), replies = CommentsParser.parseRepliesPage(page)
        return [
            "watch": "\(YouTubeWatchParser.watch(in: page, videoId: "aqz-KE-bpKQ"))",
            "related": "\(YouTubeWatchParser.relatedPage(in: page))",
            "channel": "\(YouTubeChannelParser.channelPage(in: page))",
            "avatar": YouTubeChannelParser.avatarURL(in: page) ?? "none",
            "channelSearch": YouTubeFeeds.channelSearchParams(in: page) ?? "none",
            "explore": "\(YouTubeExploreParser.page(in: page))",
            "panel": "\(YouTubePlaylistPanelParser.panel(in: page).map { "\($0)" } ?? "none")",
            "access": "\(YouTubeFeedParser.playlistAccess(in: page))",
            "setVideoIds": sorted(YouTubeFeedParser.setVideoIds(in: page)),
            "history": "\(YouTubeHistoryParser.page(in: page))",
            "hashtag": "\(YouTubeHashtagParser.page(in: page, tag: "none"))",
            "comments": "\(comments.items), \(comments.nextPageToken ?? "none"), \(comments.totalCountText ?? "none")",
            "commentSorts": sorted(comments.sortTokens),
            "replies": "\(replies)",
            "replyParams": sorted(CommentsParser.replyParams(in: page)),
            "posts": "\(YouTubePostsParser.posts(in: page))",
            "liveChat": "\(LiveChatParser.page(in: page))",
            "liveChatReplay": "\(LiveChatParser.replayPage(in: page))"
        ]
    }

    /// Dictionaries print in a new order every time
    private func sorted(_ values: [some Hashable: String]) -> String {
        values.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n")
    }

    private func feedAnswers(_ page: JSONNode) -> [String: String] {
        [
            "videos": "\(YouTubeFeedParser.videos(in: page))",
            "channels": "\(YouTubeFeedParser.channels(in: page))",
            "playlists": "\(YouTubeFeedParser.playlists(in: page))",
            "shelves": "\(YouTubeFeedParser.shelves(in: page))",
            "search": "\(YouTubeFeedParser.searchResults(in: page))",
            "shorts": "\(YouTubeFeedParser.shortsSequence(in: page))",
            "continuation": "\(YouTubeFeedParser.continuation(in: page) ?? "none")",
            "playlist": "\(YouTubeFeedParser.playlistTitle(in: page) ?? "none"), \(YouTubeFeedParser.playlistVideoCount(in: page) ?? -1)"
        ]
    }

    @Test("reads the same as last time", arguments: savedPages)
    func unchanged(_ page: URL) async throws {
        let file = folder.appendingPathComponent("results").appendingPathComponent(page.lastPathComponent)
        let now = await answers(for: try JSONNode(Data(contentsOf: page)))
        let before = try (try? Data(contentsOf: file)).map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let changed = before.keys.filter { now[$0] != before[$0] }.sorted()
        #expect(changed.isEmpty)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(before.merging(now) { old, _ in old }).write(to: file)
    }
}
