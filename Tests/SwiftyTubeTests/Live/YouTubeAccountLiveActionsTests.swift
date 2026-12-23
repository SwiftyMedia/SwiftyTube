//
//  YouTubeAccountLiveActionsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 30/11/2026.
//
//  Authenticated live tests for the mutation surface: likes, channel
//  subscriptions (+ notification preference), playlist create/edit/delete,
//  album save/unsave, and artist subscribe. Each test restores the original
//  state, so the suite is safe to re-run.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite(
    "YouTube account live actions",
    .enabled(if: LiveYouTubeConfig.isConfigured),
    .serialized
)
@MainActor
struct YouTubeAccountLiveActionsTests {
    private func session() async throws -> (InnerTubeClient, LiveYouTubeConfig) {
        try await LiveYouTubeSession.shared.authenticatedClient()
    }

    // MARK: - Video like / unlike

    @Test("Liking and unliking a video round-trips the like status")
    func videoLikeRoundTrip() async throws {
        let (client, _) = try await session()
        let seed = try await seedVideo(client: client)

        let before = likeStatus(in: try await client.nextNode(videoId: seed.videoId))

        _ = try await client.like(videoId: seed.videoId, client: .web)
        let liked = await waitFor {
            likeStatus(in: try await client.nextNode(videoId: seed.videoId)) == "LIKE"
        }
        #expect(liked)

        _ = try await client.unlike(videoId: seed.videoId, client: .web)
        let unliked = await waitFor {
            likeStatus(in: try await client.nextNode(videoId: seed.videoId)) == "INDIFFERENT"
        }
        #expect(unliked)

        // Restore the original state (a disliked video stays disliked).
        switch before {
        case "LIKE": _ = try? await client.like(videoId: seed.videoId, client: .web)
        case "DISLIKE": _ = try? await client.dislike(videoId: seed.videoId, client: .web)
        default: break
        }
    }

    // MARK: - Channel subscribe / unsubscribe (+ notifications)

    @Test("Subscribing and unsubscribing a channel round-trips, incl. notification preference")
    func channelSubscribeRoundTrip() async throws {
        let (client, _) = try await session()
        let seed = try await seedVideo(client: client)
        guard let channelId = seed.channelId else {
            Issue.record("seed video has no channelId")
            return
        }

        let wasSubscribed = try await channelSubscribed(client: client, channelId: channelId) == true

        _ = try await mutation {
            try await client.subscribe(channelId: channelId, client: .web)
        }
        let subscribed = await waitFor {
            try await channelSubscribed(client: client, channelId: channelId) == true
        }
        #expect(subscribed)

        // Only touch preferences on channels we subscribed ourselves — a
        // pre-existing subscription's real preference is unknown.
        // The bell menu is a youtube.com feature: the endpoint 400s on the
        // music.youtube.com host, so run it through a .youtube client.
        if !wasSubscribed {
            let ytClient = InnerTubeClient(config: .youtube, auth: await client.currentAuth())
            do {
                _ = try await mutation {
                    try await ytClient.setChannelNotificationPreference(
                        videoId: seed.videoId,
                        channelId: channelId,
                        preference: .all,
                        client: .web
                    )
                }
                // The bell menu lags the mutation; poll until it reflects .all.
                let readBack = await waitFor {
                    try await ytClient.channelNotificationPreference(
                        videoId: seed.videoId, channelId: channelId, client: .web
                    ) == .all
                }
                #expect(readBack)
            } catch {
                if case InnerTubeError.httpError(_, let data) = error {
                    print("LIVE ACTIONS seed=\(seed.videoId)/\(channelId) body=\(String(data: data, encoding: .utf8)?.prefix(500) ?? "?")")
                }
                Issue.record("setChannelNotificationPreference failed: \(error)")
            }
        }

        _ = try await mutation {
            try await client.unsubscribe(channelId: channelId, client: .web)
        }
        let unsubscribed = await waitFor {
            try await channelSubscribed(client: client, channelId: channelId) == false
        }
        #expect(unsubscribed)

        if wasSubscribed {
            _ = try await mutation {
                try await client.subscribe(channelId: channelId, client: .web)
            }
            let restored = await waitFor {
                try await channelSubscribed(client: client, channelId: channelId) == true
            }
            #expect(restored)
        }
    }

    // MARK: - Playlist create / add / remove / delete

    @Test("Playlist lifecycle: create, add video, remove video, delete")
    func playlistLifecycleRoundTrip() async throws {
        let (client, _) = try await session()
        let seed = try await seedVideo(client: client)

        let title = "Topi Live Test \(Int(Date().timeIntervalSince1970))"
        let created = try await client.createPlaylist(title: title, client: .web)
        guard let playlistId = PlaylistEditAction.extractPlaylistId(from: created) else {
            Issue.record("createPlaylist returned no playlistId")
            return
        }

        do {
            // Add the seed video.
            _ = try await client.editPlaylist(
                playlistId: playlistId,
                actions: PlaylistEditAction.dictionaries([
                    .addVideo(videoId: seed.videoId)
                ]),
                client: .web
            )
            let added = await waitFor {
                try await playlistContains(
                    client: client, playlistId: playlistId, videoId: seed.videoId
                )
            }
            #expect(added)

            // Remove it again — needs the playlist-scoped setVideoId.
            let page = try await client.browseNode(browseId: YouTubeFeeds.playlistBrowseId(playlistId), client: .web)
            guard let setVideoId = YouTubeFeedParser.setVideoId(
                forVideoId: seed.videoId, in: page
            ) else {
                Issue.record("added video has no setVideoId in playlist page")
                return
            }
            _ = try await client.editPlaylist(
                playlistId: playlistId,
                actions: PlaylistEditAction.dictionaries([
                    .removeVideo(setVideoId: setVideoId)
                ]),
                client: .web
            )
            let removed = await waitFor {
                !(try await playlistContains(
                    client: client, playlistId: playlistId, videoId: seed.videoId
                ))
            }
            #expect(removed)
        } catch {
            _ = try? await client.deletePlaylist(playlistId: playlistId, client: .web)
            throw error
        }

        _ = try await client.deletePlaylist(playlistId: playlistId, client: .web)
    }

    @Test("Moving a playlist video reorders it on the server")
    func playlistMoveRoundTrip() async throws {
        let (client, _) = try await session()
        let seed = try await seedVideo(client: client)
        let second = try await secondVideoId(client: client, excluding: seed.videoId)

        let title = "Topi Move Test \(Int(Date().timeIntervalSince1970))"
        let created = try await client.createPlaylist(title: title, client: .web)
        guard let playlistId = PlaylistEditAction.extractPlaylistId(from: created) else {
            Issue.record("createPlaylist returned no playlistId")
            return
        }

        do {
            // Add two distinct videos so there is a real successor/predecessor.
            _ = try await client.editPlaylist(
                playlistId: playlistId,
                actions: PlaylistEditAction.dictionaries([
                    .addVideo(videoId: seed.videoId),
                    .addVideo(videoId: second)
                ]),
                client: .web
            )
            let added = await waitFor {
                try await self.playlistVideoIds(client: client, playlistId: playlistId).count == 2
            }
            try #require(added, "playlist never showed both videos")

            // Collect setVideoIds keyed by videoId — they are playlist-scoped.
            func setIds() async throws -> [String: String] {
                let page = try await client.browseNode(
                    browseId: YouTubeFeeds.playlistBrowseId(playlistId), client: .web
                )
                var map: [String: String] = [:]
                for video in YouTubeFeedParser.videos(in: page) {
                    if let setId = YouTubeFeedParser.setVideoId(forVideoId: video.videoId, in: page) {
                        map[video.videoId] = setId
                    }
                }
                return map
            }

            var ids = try await setIds()
            guard let movedSetId = ids[seed.videoId],
                  let successorSetId = ids[second] else {
                Issue.record("missing setVideoIds: \(ids)")
                return
            }
            // Initial order is insertion order: seed first, second last.
            #expect(try await playlistVideoIds(client: client, playlistId: playlistId).first == seed.videoId)

            // Move seed AFTER second — lands at the end.
            _ = try await client.editPlaylist(
                playlistId: playlistId,
                actions: PlaylistEditAction.dictionaries([
                    .moveVideoAfter(setVideoId: movedSetId, predecessorSetVideoId: successorSetId)
                ]),
                client: .web
            )
            let moved = await waitFor {
                try await self.playlistVideoIds(client: client, playlistId: playlistId).first == second
            }
            #expect(moved, "moveVideoAfter did not reorder the playlist")

            // Move it back BEFORE second — lands at the top again.
            ids = try await setIds()
            guard let movedSetId2 = ids[seed.videoId],
                  let successorSetId2 = ids[second] else {
                Issue.record("missing setVideoIds after move: \(ids)")
                return
            }
            _ = try await client.editPlaylist(
                playlistId: playlistId,
                actions: PlaylistEditAction.dictionaries([
                    .moveVideoBefore(setVideoId: movedSetId2, successorSetVideoId: successorSetId2)
                ]),
                client: .web
            )
            let restored = await waitFor {
                try await self.playlistVideoIds(client: client, playlistId: playlistId).first == seed.videoId
            }
            #expect(restored, "moveVideoBefore did not reorder the playlist")
        } catch {
            _ = try? await client.deletePlaylist(playlistId: playlistId, client: .web)
            throw error
        }

        _ = try? await client.deletePlaylist(playlistId: playlistId, client: .web)
    }

    /// A second distinct video id from the music home feed.
    private func secondVideoId(client: InnerTubeClient, excluding first: String) async throws -> String {
        let json = try await client.browseNode(browseId: "FEmusic_home")
        var videoIds: [String] = []
        var stack: [Any] = [json.dictionary ?? [:]]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let videoId = dict["videoId"] as? String,
                   Self.isVideoBrowseId(videoId), videoId != first, !videoIds.contains(videoId) {
                    videoIds.append(videoId)
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        guard let id = videoIds.first else {
            throw LiveLoginError.rejected("no second seed video on FEmusic_home")
        }
        return id
    }

    /// Ordered video ids in a playlist page (first page only — test playlists are tiny).
    private func playlistVideoIds(client: InnerTubeClient, playlistId: String) async throws -> [String] {
        let page = try await client.browseNode(
            browseId: YouTubeFeeds.playlistBrowseId(playlistId), client: .web
        )
        return YouTubeFeedParser.videos(in: page).map(\.videoId)
    }

    // MARK: - Album save / unsave

    @Test("Saving and unsaving an album round-trips library membership")
    func albumSaveRoundTrip() async throws {
        let (client, _) = try await session()
        guard let albumId = try await discoverBrowseId(prefix: "MPREb_", client: client) else {
            print("LIVE ACTIONS: no album browseId discovered, skipping")
            return
        }

        let mutations = MutationService(client: client, store: MockSyncStore())
        let wasSaved = try await albumInLibrary(client: client, browseId: albumId)

        if wasSaved {
            try await mutations.unsaveAlbum(browseId: albumId)
            let cleared = await waitFor {
                !(try await albumInLibrary(client: client, browseId: albumId))
            }
            #expect(cleared)
        }

        try await mutations.saveAlbum(browseId: albumId, title: "Live Test Album")
        let saved = await waitFor {
            try await albumInLibrary(client: client, browseId: albumId)
        }
        #expect(saved)

        try await mutations.unsaveAlbum(browseId: albumId)
        let removed = await waitFor {
            !(try await albumInLibrary(client: client, browseId: albumId))
        }
        #expect(removed)

        if wasSaved {
            try await mutations.saveAlbum(browseId: albumId, title: "Live Test Album")
            let restored = await waitFor {
                try await albumInLibrary(client: client, browseId: albumId)
            }
            #expect(restored)
        }
    }

    // MARK: - Artist subscribe / unsubscribe

    @Test("Subscribing and unsubscribing an artist round-trips channel state")
    func artistSubscribeRoundTrip() async throws {
        let (client, _) = try await session()
        let seed = try await seedVideo(client: client)
        guard let channelId = seed.channelId else {
            Issue.record("seed video has no channelId")
            return
        }

        // Artist subscribe is a channel subscribe underneath; artistId is
        // local bookkeeping, so the channel id doubles as a stable key.
        let mutations = MutationService(client: client, store: MockSyncStore())

        let wasSubscribed = try await channelSubscribed(client: client, channelId: channelId) == true

        try await mutations.subscribeArtist(channelId: channelId, artistId: channelId)
        let subscribed = await waitFor {
            try await channelSubscribed(client: client, channelId: channelId) == true
        }
        #expect(subscribed)

        try await mutations.unsubscribeArtist(channelId: channelId, artistId: channelId)
        let unsubscribed = await waitFor {
            try await channelSubscribed(client: client, channelId: channelId) == false
        }
        #expect(unsubscribed)

        if wasSubscribed {
            try await mutations.subscribeArtist(channelId: channelId, artistId: channelId)
            let restored = await waitFor {
                try await channelSubscribed(client: client, channelId: channelId) == true
            }
            #expect(restored)
        }
    }

    // MARK: - Helpers

    private struct SeedVideo {
        var videoId: String
        var channelId: String?
    }

    /// Video ids come from music feed rows; the channel id is read back from
    /// the web `/next` owner block so the pair is always consistent.
    private func seedVideo(client: InnerTubeClient) async throws -> SeedVideo {
        let json = try await client.browseNode(browseId: "FEmusic_home")
        var videoIds: [String] = []
        var stack: [Any] = [json.dictionary ?? [:]]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let videoId = dict["videoId"] as? String,
                   Self.isVideoBrowseId(videoId), !videoIds.contains(videoId) {
                    videoIds.append(videoId)
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        for videoId in videoIds.prefix(8) {
            guard let next = try? await client.nextNode(videoId: videoId, client: .web) else { continue }
            let watch = YouTubeWatchParser.watch(in: next, videoId: videoId)
            if let channelId = watch.video?.channelId, !channelId.isEmpty {
                return SeedVideo(videoId: videoId, channelId: channelId)
            }
        }
        throw LiveLoginError.rejected("no seed video with a resolvable channel on FEmusic_home")
    }

    /// YouTube video ids are exactly 11 chars of [A-Za-z0-9_-] and never
    /// carry a known browseId prefix.
    private static func isVideoBrowseId(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        for prefix in ["UC", "VL", "PL", "RD", "OLAK", "MPRE", "MPSP", "FE"] where id.hasPrefix(prefix) {
            return false
        }
        return id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// `likeStatus` ("LIKE"/"DISLIKE"/"INDIFFERENT") of the like button in a
    /// `/next` response.
    private func likeStatus(in json: JSONNode) -> String? {
        var found: String?
        var stack: [Any] = [json.dictionary ?? [:]]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let status = dict["likeStatus"] as? String {
                    found = status
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }

    /// First string value anywhere in `json` starting with `prefix` — used to
    /// find album (`MPREb_`) browse ids in search responses.
    private func discoverBrowseId(prefix: String, client: InnerTubeClient) async throws -> String? {
        for query in ["lofi", "jazz", "synthwave", "classical"] {
            guard let json = try? await client.searchNode(query: query) else { continue }
            var found: String?
            var stack: [Any] = [json.dictionary ?? [:]]
            while let node = stack.popLast() {
                if let dict = node as? [String: Any] {
                    for value in dict.values {
                        if let string = value as? String, string.hasPrefix(prefix) {
                            found = string
                            break
                        }
                        stack.append(value)
                    }
                    if found != nil { break }
                } else if let array = node as? [Any] {
                    stack.append(contentsOf: array)
                }
            }
            if let found { return found }
        }
        return nil
    }

    private func playlistContains(
        client: InnerTubeClient, playlistId: String, videoId: String
    ) async throws -> Bool {
        let page = try await client.browseNode(browseId: YouTubeFeeds.playlistBrowseId(playlistId), client: .web)
        return YouTubeFeedParser.videos(in: page).contains { $0.videoId == videoId }
    }

    private func albumInLibrary(client: InnerTubeClient, browseId: String) async throws -> Bool {
        let page = try await client.browseNode(browseId: "FEmusic_liked_albums")
        var found = false
        var stack: [Any] = [page.dictionary ?? [:]]
        while let node = stack.popLast(), !found {
            if let dict = node as? [String: Any] {
                for value in dict.values {
                    if value as? String == browseId {
                        found = true
                        break
                    }
                    stack.append(value)
                }
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }

    /// Subscription state from the channel page — the music client's `/next`
    /// carries no subscribe button.
    private func channelSubscribed(
        client: InnerTubeClient, channelId: String
    ) async throws -> Bool? {
        let json = try await client.browseNode(browseId: channelId)
        return YouTubeWatchParser.isSubscribed(in: json)
    }

    /// Mutation endpoints occasionally return a transient 400/429/5xx —
    /// retry once before failing.
    private func mutation<T>(_ op: () async throws -> T) async throws -> T {
        do {
            return try await op()
        } catch let error as InnerTubeError {
            if case .httpError(let status, _) = error,
               status == 400 || status == 429 || status >= 500 {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                return try await op()
            }
            throw error
        }
    }

    private func waitFor(
        timeout: TimeInterval = 25,
        _ condition: @escaping () async throws -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? await condition()) == true { return true }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }
}
