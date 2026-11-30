//
//  InnerTubeClient+Music.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

public extension InnerTubeClient {
    /// YouTube Music queue (`music/get_queue`) — the "Up next" list plus
    /// autoplay continuation. `playlistId` is required in practice: the
    /// endpoint 400s on `videoId`-only requests — pass the radio/playlist
    /// the song belongs to (`RD…`, `VL…`, …). Parse the response with
    /// `YouTubeMusicQueueParser`.
    func musicQueue(
        videoId: String? = nil,
        playlistId: String? = nil,
        params: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        var body: [String: Any] = ["context": contextDict(client: client, locale: locale)]
        if let videoId { body["videoId"] = videoId }
        if let playlistId { body["playlistId"] = playlistId }
        if let params { body["params"] = params }
        return try await post(endpoint: "music/get_queue", body: body, client: client)
    }

    /// YouTube Music search with a result-type filter. `params` comes from
    /// `YouTubeMusicSearchFilter.searchParams(ignoreSpelling:)`; pass nil
    /// filter for unfiltered search.
    func musicSearch(
        query: String,
        filter: YouTubeMusicSearchFilter? = nil,
        ignoreSpelling: Bool = true,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await search(
            query: query,
            params: filter?.searchParams(ignoreSpelling: ignoreSpelling),
            continuation: continuation,
            client: client,
            locale: locale
        )
    }

    /// YouTube Music autocomplete (`music/get_search_suggestions`).
    /// Returns raw JSON; parse with `YouTubeMusicSearchParser.suggestions`.
    func musicSearchSuggestions(
        query: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "input": query
        ]
        return try await post(endpoint: "music/get_search_suggestions", body: body, client: client)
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
        let page = try await browse(browseId: browseId, client: client, locale: locale)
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
