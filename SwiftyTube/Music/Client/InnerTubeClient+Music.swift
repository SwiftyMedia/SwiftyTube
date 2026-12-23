//
//  InnerTubeClient+Music.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

public extension InnerTubeClient {
    /// The "Up next" list and its autoplay songs (`music/get_queue`); read it with `YouTubeMusicQueueParser`
    /// - Parameter playlistId: The radio or playlist the song belongs to (`RD…`, `VL…`); a video id alone gets a 400
    func musicQueueNode(
        videoId: String? = nil,
        playlistId: String? = nil,
        params: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let videoId { body["videoId"] = videoId }
        if let playlistId { body["playlistId"] = playlistId }
        if let params { body["params"] = params }
        return try await postNode(endpoint: "music/get_queue", body: body, client: client)
    }

    /// Search, limited to one kind of result by `filter`
    func musicSearchNode(
        query: String,
        filter: YouTubeMusicSearchFilter? = nil,
        ignoreSpelling: Bool = true,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        try await searchNode(
            query: query, params: filter?.searchParams(ignoreSpelling: ignoreSpelling), continuation: continuation,
            client: client, locale: locale
        )
    }

    /// Autocomplete (`music/get_search_suggestions`); read it with `YouTubeMusicSearchParser.suggestions`
    func musicSearchSuggestionsNode(
        query: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        let body: [String: Any] = ["context": contextDict(client: client, locale: locale), "input": query]
        return try await postNode(endpoint: "music/get_search_suggestions", body: body, client: client)
    }

    /// `musicQueueNode` as a dictionary
    @available(*, deprecated, renamed: "musicQueueNode")
    func musicQueue(
        videoId: String? = nil,
        playlistId: String? = nil,
        params: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await musicQueueNode(
            videoId: videoId, playlistId: playlistId, params: params, client: client, locale: locale
        ).dictionary ?? [:]
    }

    /// `musicSearchNode` as a dictionary
    @available(*, deprecated, renamed: "musicSearchNode")
    func musicSearch(
        query: String,
        filter: YouTubeMusicSearchFilter? = nil,
        ignoreSpelling: Bool = true,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await musicSearchNode(
            query: query, filter: filter, ignoreSpelling: ignoreSpelling, continuation: continuation, client: client, locale: locale
        ).dictionary ?? [:]
    }

    /// `musicSearchSuggestionsNode` as a dictionary
    @available(*, deprecated, renamed: "musicSearchSuggestionsNode")
    func musicSearchSuggestions(
        query: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await musicSearchSuggestionsNode(query: query, client: client, locale: locale).dictionary ?? [:]
    }

    // MARK: - Liked songs

    /// Adds a song to Liked Songs. Liked Songs is playlist `LM`; the add
    /// goes through `browse/edit_playlist` like any other playlist.
    func addToLikedSongs(
        videoId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws {
        let actions = PlaylistEditAction.dictionaries([.addVideo(videoId: videoId)])
        _ = try await editPlaylist(
            playlistId: YouTubeMusicFeedIds.likedSongsPlaylistId,
            actions: actions,
            client: client,
            locale: locale
        )
    }

    /// Removes a song from Liked Songs. Resolves the entry's `setVideoId`
    /// from the `VLLM` browse page first — `edit_playlist` addresses slots,
    /// not video ids.
    func removeFromLikedSongs(
        videoId: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws {
        let browseId = YouTubeFeeds.playlistBrowseId(YouTubeMusicFeedIds.likedSongsPlaylistId)
        let page = try await browseNode(browseId: browseId, client: client, locale: locale)
        guard let setVideoId = YouTubeFeedParser.setVideoId(forVideoId: videoId, in: page) else {
            throw InnerTubeError.decodingFailed
        }
        let actions = PlaylistEditAction.dictionaries([.removeVideo(setVideoId: setVideoId)])
        _ = try await editPlaylist(
            playlistId: YouTubeMusicFeedIds.likedSongsPlaylistId,
            actions: actions,
            client: client,
            locale: locale
        )
    }
}

/// YouTube Music feed/playlist ids that don't belong on the main-YouTube
/// `YouTubeFeeds` list.
public enum YouTubeMusicFeedIds: Sendable {
    /// "Liked songs" — a real playlist (`LM`) editable via `browse/edit_playlist`.
    public static let likedSongsPlaylistId = "LM"
}
