//
//  MutationService.swift
//  SwiftyTube
//
//  Created by 686udjie on 09/10/2026.
//

import Foundation

/// The one playlist-rating call podcast mutations need. Extracted so tests can
/// assert the endpoint choice (podcasts are library playlists, not channels)
/// without touching the network.
protocol PodcastRatingTransport: Sendable {
    func ratePodcastPlaylist(playlistId: String, rating: String) async throws -> [String: Any]
}

extension InnerTubeClient: PodcastRatingTransport {
    func ratePodcastPlaylist(playlistId: String, rating: String) async throws -> [String: Any] {
        try await ratePlaylist(playlistId: playlistId, rating: rating, client: nil, locale: nil)
    }
}

public actor MutationService {
    private let client: InnerTubeClient
    private let store: any LibrarySyncStore
    private let podcastRater: any PodcastRatingTransport

    public init(client: InnerTubeClient, store: any LibrarySyncStore) {
        self.client = client
        self.store = store
        self.podcastRater = client
    }

    init(
        client: InnerTubeClient,
        store: any LibrarySyncStore,
        podcastRater: any PodcastRatingTransport
    ) {
        self.client = client
        self.store = store
        self.podcastRater = podcastRater
    }

    private func emptySong(id: String, liked: Bool, addToken: String = "") -> SyncSong {
        SyncSong.skeleton(id: id, liked: liked, addToken: addToken)
    }

    private static let orphanRepairInterval: TimeInterval = 10 * 60
    private static let orphanRepairBatchSize = 10

    private var lastOrphanRepair: Date?
    private var unrecoverableOrphans = Set<String>()

    private func enrichEmptySong(_ song: SyncSong) async -> SyncSong {
        guard song.title.isEmpty else { return song }
        guard let metadata = try? await fetchSongMetadata(videoId: song.id) else { return song }
        return SyncSong.merging(song, with: metadata)
    }

    private func fetchSongMetadata(videoId: String) async throws -> SongMetadata? {
        let json = try await client.player(videoId: videoId)
        guard let info = YouTubeMusicWatchParser.watch(in: json) else { return nil }
        return SongMetadata(
            title: info.title,
            artistName: info.artistName,
            thumbnailUrl: info.thumbnailUrl,
            duration: info.durationSeconds,
            albumName: nil
        )
    }

    public func repairOrphanSongs() async {
        if let last = lastOrphanRepair, Date().timeIntervalSince(last) < Self.orphanRepairInterval {
            return
        }
        lastOrphanRepair = Date()
        let orphans: [String]
        do {
            orphans = try await store.fetchOrphanSongIds().filter { !unrecoverableOrphans.contains($0) }
        } catch {
            return
        }
        guard !orphans.isEmpty else { return }
        for id in orphans.prefix(Self.orphanRepairBatchSize) {
            do {
                guard let metadata = try await fetchSongMetadata(videoId: id),
                      !metadata.title.isEmpty else {
                    unrecoverableOrphans.insert(id)
                    continue
                }
                let repaired = SyncSong.merging(
                    SyncSong.skeleton(id: id, liked: false),
                    with: metadata
                )
                try await store.insertSongIgnoringConflicts(repaired)
            } catch {
                continue
            }
        }
    }

    public func likeSong(videoId: String) async throws {
        var song: SyncSong
        if let existing = try await store.fetchSong(id: videoId) {
            song = existing
        } else {
            let skeleton = emptySong(id: videoId, liked: false)
            song = await enrichEmptySong(skeleton)
        }
        song.liked = true
        song.modifyDate = Date()
        try await store.saveSong(song)
        let applied = song
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.like(videoId: videoId) },
            rollback: {
                var restored = applied
                restored.liked = false
                try? await self.store.saveSong(restored)
            }
        )
    }

    public func unlikeSong(videoId: String) async throws {
        var song: SyncSong
        if let existing = try await store.fetchSong(id: videoId) {
            song = existing
        } else {
            let skeleton = emptySong(id: videoId, liked: true)
            song = await enrichEmptySong(skeleton)
        }
        song.liked = false
        song.modifyDate = Date()
        try await store.saveSong(song)
        let applied = song
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.unlike(videoId: videoId) },
            rollback: {
                var restored = applied
                restored.liked = true
                try? await self.store.saveSong(restored)
            }
        )
    }

    public func addToLibrary(videoId: String, addToken: String) async throws {
        var song: SyncSong
        if let existing = try await store.fetchSong(id: videoId) {
            song = existing
        } else {
            let skeleton = emptySong(id: videoId, liked: false, addToken: addToken)
            song = await enrichEmptySong(skeleton)
        }
        song.inLibrary = song.inLibrary ?? Date()
        song.modifyDate = Date()
        try await store.saveSong(song)
        let applied = song
        guard !addToken.isEmpty else { return }
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.feedback(tokens: [addToken]) },
            rollback: {
                var restored = applied
                restored.inLibrary = nil
                try? await self.store.saveSong(restored)
            }
        )
    }

    public func removeFromLibrary(videoId: String, removeToken: String) async throws {
        var song: SyncSong?
        if var existing = try await store.fetchSong(id: videoId) {
            existing.inLibrary = nil
            existing.modifyDate = Date()
            song = existing
            try await store.saveSong(existing)
        }
        guard !removeToken.isEmpty else { return }
        let applied = song
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.feedback(tokens: [removeToken]) },
            rollback: {
                if var restored = applied {
                    restored.inLibrary = Date()
                    restored.modifyDate = Date()
                    try? await self.store.saveSong(restored)
                }
            }
        )
    }

    /// `edit_playlist`/`playlist/*` endpoints want the bare playlist id —
    /// callers may hold the `VL…` browse id (library rows store it verbatim).
    private static func remotePlaylistId(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
    }

    // MARK: - Playlist edits

    private var editingPlaylists: Set<String> = []
    private var playlistWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    /// Waits for earlier edits of the playlist, in the order they came, so a rollback only ever undoes its own entries
    private func beginEditing(_ playlistId: String) async {
        let key = Self.remotePlaylistId(playlistId)
        guard editingPlaylists.contains(key) else {
            editingPlaylists.insert(key)
            return
        }
        // The edit before hands the playlist straight over, so a newcomer can't slip in between
        await withCheckedContinuation { playlistWaiters[key, default: []].append($0) }
    }

    private func endEditing(_ playlistId: String) {
        let key = Self.remotePlaylistId(playlistId)
        guard var waiters = playlistWaiters[key], !waiters.isEmpty else {
            editingPlaylists.remove(key)
            return
        }
        let next = waiters.removeFirst()
        playlistWaiters[key] = waiters.isEmpty ? nil : waiters
        next.resume()
    }

    public func addToPlaylist(playlistId: String, songId: String, setVideoId: String? = nil) async throws {
        await beginEditing(playlistId)
        defer { endEditing(playlistId) }
        // A failed lookup must not pass for a local playlist and skip YouTube
        let entity = try await store.fetchPlaylist(id: playlistId)
        let isLocal = entity?.browseId == nil
        let remoteId = Self.remotePlaylistId(playlistId)

        let entry = SyncPlaylistEntry(playlistId: playlistId, songId: songId, position: 0, setVideoId: setVideoId)
        // A song already in the playlist keeps its entry if YouTube refuses
        let inserted = try await store.insertMapIfAbsent(entry)
        guard !isLocal else { return }

        let actions = PlaylistEditAction.dictionaries([.addVideo(videoId: songId, setVideoId: setVideoId)])
        try await OptimisticMutation.attemptingRemote(
            { try Self.requireSuccess(await self.client.editPlaylist(playlistId: remoteId, actions: actions)) },
            rollback: {
                if inserted { try? await self.store.deleteMapEntry(playlistId: playlistId, songId: songId) }
            }
        )
    }

    /// Adds every song of `sourcePlaylistId` to `playlistId` in one edit; `songIds` are its songs, stored locally first
    public func addPlaylistToPlaylist(playlistId: String, sourcePlaylistId: String, songIds: [String]) async throws {
        await beginEditing(playlistId)
        defer { endEditing(playlistId) }
        let entity = try await store.fetchPlaylist(id: playlistId)
        // Only entries this call adds are undone; songs already in the playlist keep theirs
        var added: [String] = []
        let undo = { [store] (songIds: [String]) in
            for songId in songIds {
                do {
                    try await store.deleteMapEntry(playlistId: playlistId, songId: songId)
                } catch {
                    SwiftyTubeLog.error("Couldn't undo \(songId) in \(playlistId): \(error.localizedDescription)")
                }
            }
        }
        do {
            for songId in songIds {
                let entry = SyncPlaylistEntry(playlistId: playlistId, songId: songId, position: 0, setVideoId: nil)
                if try await store.insertMapIfAbsent(entry) { added.append(songId) }
            }
        } catch {
            await undo(added)
            throw error
        }
        guard entity?.browseId != nil else { return }

        let actions = PlaylistEditAction.dictionaries([.addPlaylist(playlistId: sourcePlaylistId)])
        let inserted = added
        try await OptimisticMutation.attemptingRemote(
            { try Self.requireSuccess(await self.client.editPlaylist(playlistId: Self.remotePlaylistId(playlistId), actions: actions)) },
            rollback: { await undo(inserted) }
        )
    }

    /// An edit answered with a status that isn't success was refused, even with HTTP 200
    private static func requireSuccess(_ reply: [String: Any]) throws {
        if let status = reply["status"] as? String, status != "STATUS_SUCCEEDED" {
            SwiftyTubeLog.error("edit_playlist status=\(status)")
            throw MutationError.playlistEditRefused(status: status)
        }
    }

    public func removeFromPlaylist(playlistId: String, songId: String, setVideoId: String) async throws {
        await beginEditing(playlistId)
        defer { endEditing(playlistId) }
        let entity = try await store.fetchPlaylist(id: playlistId)
        let isLocal = entity?.browseId == nil

        if !isLocal {
            let actions = PlaylistEditAction.dictionaries([.removeVideo(setVideoId: setVideoId)])
            do {
                _ = try await client.editPlaylist(
                    playlistId: Self.remotePlaylistId(playlistId), actions: actions
                )
            } catch {
                throw error
            }
        }

        try await store.deleteMapEntry(playlistId: playlistId, songId: songId)
    }

    /// Moves a playlist entry before `successorSetVideoId` — pass `nil` to
    /// move it to the end of the playlist. Remote playlists only; local
    /// ordering is just store positions.
    public func moveInPlaylistBefore(
        playlistId: String,
        setVideoId: String,
        successorSetVideoId: String? = nil
    ) async throws {
        try await moveInPlaylist(
            playlistId: playlistId,
            actions: [.moveVideoBefore(setVideoId: setVideoId, successorSetVideoId: successorSetVideoId)]
        )
    }

    /// Moves a playlist entry directly after `predecessorSetVideoId`.
    /// Remote playlists only; local ordering is just store positions.
    public func moveInPlaylistAfter(
        playlistId: String,
        setVideoId: String,
        predecessorSetVideoId: String
    ) async throws {
        try await moveInPlaylist(
            playlistId: playlistId,
            actions: [.moveVideoAfter(setVideoId: setVideoId, predecessorSetVideoId: predecessorSetVideoId)]
        )
    }

    private func moveInPlaylist(playlistId: String, actions: [PlaylistEditAction]) async throws {
        let entity = try await store.fetchPlaylist(id: playlistId)
        guard entity?.browseId != nil else {
            SwiftyTubeLog.debug("moveInPlaylist: \(playlistId) has no browseId — treated as local, skipping remote")
            return
        }
        let remoteId = Self.remotePlaylistId(playlistId)
        SwiftyTubeLog.debug("moveInPlaylist: playlistId=\(playlistId) remoteId=\(remoteId) actions=\(actions)")
        let response = try await client.editPlaylist(
            playlistId: remoteId,
            actions: PlaylistEditAction.dictionaries(actions)
        )
        SwiftyTubeLog.debug("moveInPlaylist response keys=\(response.keys.sorted()) status=\(response["status"] ?? "none")")
    }

    public func createPlaylist(title: String, description: String? = nil) async throws -> String {
        let json = try await client.createPlaylist(title: title, description: description)
        guard let playlistId = PlaylistEditAction.extractPlaylistId(from: json) else {
            throw MutationError.playlistCreationFailed
        }
        let entity = SyncPlaylist(
            id: playlistId,
            browseId: "VL\(playlistId)",
            name: title,
            isEditable: true,
            bookmarkedAt: Date(),
            remoteSongCount: 0
        )
        _ = try await store.insertOrReplacePlaylist(entity)
        return playlistId
    }

    public func deletePlaylist(playlistId: String) async throws {
        await beginEditing(playlistId)
        defer { endEditing(playlistId) }
        let entity = try await store.fetchPlaylist(id: playlistId)
        let isLocal = entity?.browseId == nil

        if !isLocal {
            do {
                _ = try await client.deletePlaylist(
                    playlistId: Self.remotePlaylistId(playlistId)
                )
            } catch {
                throw error
            }
        }

        try await store.deleteMapsForPlaylist(playlistId: playlistId)
        try await store.deletePlaylist(id: playlistId)
    }

    public func renamePlaylist(playlistId: String, newName: String) async throws {
        guard var entity = try? await store.fetchPlaylist(id: playlistId) else {
            throw NSError(domain: "MutationService", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Playlist not found"])
        }

        let isLocal = entity.browseId == nil

        if !isLocal {
            let actions = PlaylistEditAction.dictionaries([.renamePlaylist(name: newName)])
            _ = try await client.editPlaylist(
                playlistId: Self.remotePlaylistId(playlistId), actions: actions
            )
        }

        entity.name = newName
        try await store.savePlaylist(entity)
    }

    public func subscribeArtist(channelId: String, artistId: String) async throws {
        var entity: SyncArtist?
        if var existing = try await store.fetchArtist(id: artistId) {
            existing.bookmarkedAt = Date()
            existing.channelId = channelId
            entity = existing
            try await store.saveArtist(existing)
        }
        let applied = entity
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.subscribe(channelId: channelId) },
            rollback: {
                if var restored = applied {
                    restored.bookmarkedAt = nil
                    restored.channelId = nil
                    try? await self.store.saveArtist(restored)
                }
            }
        )
    }

    public func unsubscribeArtist(channelId: String, artistId: String) async throws {
        var entity: SyncArtist?
        if var existing = try await store.fetchArtist(id: artistId) {
            existing.bookmarkedAt = nil
            entity = existing
            try await store.saveArtist(existing)
        }
        let applied = entity
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.unsubscribe(channelId: channelId) },
            rollback: {
                if var restored = applied {
                    restored.bookmarkedAt = restored.bookmarkedAt ?? Date()
                    try? await self.store.saveArtist(restored)
                }
            }
        )
    }

    // MARK: - Albums

    public func saveAlbum(
        browseId: String,
        title: String,
        thumbnailUrl: String? = nil,
        playlistId: String? = nil,
        songCount: Int = 0,
        duration: Int = 0
    ) async throws {
        var resolvedPlaylistId = playlistId?.isEmpty == false ? playlistId : nil
        let fetchedAlbum = try await store.fetchAlbum(id: browseId)
        if resolvedPlaylistId == nil, let stored = fetchedAlbum?.playlistId, !stored.isEmpty {
            resolvedPlaylistId = stored
        }
        if resolvedPlaylistId == nil {
            resolvedPlaylistId = try await albumPlaylistId(browseId: browseId)
        }
        if var existing = fetchedAlbum {
            existing.bookmarkedAt = Date()
            if let thumbnailUrl { existing.thumbnailUrl = thumbnailUrl }
            if let resolvedPlaylistId { existing.playlistId = resolvedPlaylistId }
            if !title.isEmpty { existing.title = title }
            if songCount > 0 { existing.songCount = songCount }
            if duration > 0 { existing.duration = duration }
            try await store.saveAlbum(existing)
        } else {
            let entity = SyncAlbum(
                id: browseId,
                title: title,
                playlistId: resolvedPlaylistId,
                thumbnailUrl: thumbnailUrl,
                songCount: songCount,
                duration: duration,
                bookmarkedAt: Date()
            )
            try await store.saveAlbum(entity)
        }
        guard let pid = resolvedPlaylistId else {
            SwiftyTubeLog.error("saveAlbum: no playlistId for \(browseId), local-only")
            return
        }
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.ratePlaylist(playlistId: pid, rating: "LIKE") },
            rollback: {
                if var restored = try? await self.store.fetchAlbum(id: browseId) {
                    restored.bookmarkedAt = nil
                    try? await self.store.saveAlbum(restored)
                }
            }
        )
    }

    public func unsaveAlbum(browseId: String, playlistId: String? = nil) async throws {
        var hadBookmark = false
        var existingPlaylistId = playlistId?.isEmpty == false ? playlistId : nil
        if var existing = try await store.fetchAlbum(id: browseId) {
            hadBookmark = existing.bookmarkedAt != nil
            existing.bookmarkedAt = nil
            if existingPlaylistId == nil, let stored = existing.playlistId, !stored.isEmpty {
                existingPlaylistId = stored
            }
            try await store.saveAlbum(existing)
        }
        if existingPlaylistId == nil {
            existingPlaylistId = try await albumPlaylistId(browseId: browseId)
        }
        guard let pid = existingPlaylistId else {
            SwiftyTubeLog.error("unsaveAlbum: no playlistId for \(browseId), local-only")
            return
        }
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.client.ratePlaylist(playlistId: pid, rating: "INDIFFERENT") },
            rollback: {
                if hadBookmark, var restored = try? await self.store.fetchAlbum(id: browseId) {
                    restored.bookmarkedAt = Date()
                    try? await self.store.saveAlbum(restored)
                }
            }
        )
    }
}

// Kept out of the actor's main body to hold it under the type-length limit;
// still actor-isolated, with access to its private members.
extension MutationService {
    // MARK: - Playlist resolution (albums / podcasts)

    /// First `likeEndpoint.target.playlistId` found anywhere in the JSON.
    /// Album detail pages target `OLAK…` playlists; podcast shows target the
    /// show's `PL…` playlist. Episodes use `videoId` targets, so they are
    /// skipped naturally.
    static func likeEndpointPlaylistId(in value: Any) -> String? {
        var stack: [Any] = [value]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let like = dict["likeEndpoint"] as? [String: Any],
                   let target = like["target"] as? [String: Any],
                   let pid = target["playlistId"] as? String, !pid.isEmpty {
                    return pid
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return nil
    }

    /// The playlist id in the page's canonical/applink URLs (`?list=…`).
    static func canonicalPlaylistId(in json: [String: Any]) -> String? {
        guard let microformat = json["microformat"] as? [String: Any],
              let renderer = microformat["microformatDataRenderer"] as? [String: Any] else {
            return nil
        }
        for key in ["urlCanonical", "urlApplinksWeb", "urlApplinksIos", "urlApplinksAndroid"] {
            guard let url = renderer[key] as? String,
                  let components = URLComponents(string: url),
                  let list = components.queryItems?.first(where: { $0.name == "list" })?.value,
                  !list.isEmpty else { continue }
            return list
        }
        return nil
    }

    private func albumPlaylistId(browseId: String) async throws -> String? {
        let json = try await client.browse(browseId: browseId)
        if let pid = Self.likeEndpointPlaylistId(in: json), pid.hasPrefix("OLAK") {
            return pid
        }
        if let pid = Self.canonicalPlaylistId(in: json), pid.hasPrefix("OLAK") {
            return pid
        }
        return nil
    }

    // MARK: - Podcasts

    /// Podcast subscribe = rating the show's backing playlist. The browse id
    /// embeds it (`MPSP` + `PL…`); `subscription/subscribe` rejects show ids
    /// with 400 INVALID_ARGUMENT.
    static func podcastPlaylistId(fromBrowseId browseId: String) -> String? {
        guard browseId.hasPrefix("MPSP") else { return nil }
        let remainder = browseId.dropFirst(4)
        if remainder.hasPrefix("PL") { return String(remainder) }
        if remainder.hasPrefix("L") { return "P" + remainder }
        return nil
    }

    /// Fallback for non-canonical browse ids: read the show's save-toggle
    /// `likeEndpoint` or canonical playlist URL from a browse response.
    static func podcastPlaylistId(in json: [String: Any]) -> String? {
        if let pid = likeEndpointPlaylistId(in: json), pid.hasPrefix("PL") {
            return pid
        }
        if let pid = canonicalPlaylistId(in: json), pid.hasPrefix("PL") {
            return pid
        }
        return nil
    }

    private func podcastPlaylistId(browseId: String) async throws -> String? {
        if let direct = Self.podcastPlaylistId(fromBrowseId: browseId) {
            return direct
        }
        let json = try await client.browse(browseId: browseId)
        return Self.podcastPlaylistId(in: json)
    }

    public func subscribePodcast(
        browseId: String,
        name: String,
        thumbnailUrl: String? = nil,
        channelId: String? = nil,
        feedbackToken: String? = nil
    ) async throws {
        _ = channelId // Podcasts are library playlists, not channel subscriptions.
        if var existing = try await store.fetchPodcast(id: browseId) {
            existing.subscribedAt = Date()
            if !name.isEmpty { existing.name = name }
            if let thumbnailUrl { existing.thumbnailUrl = thumbnailUrl }
            try await store.savePodcast(existing)
        } else {
            let entity = SyncPodcast(
                id: browseId,
                name: name,
                thumbnailUrl: thumbnailUrl,
                subscribedAt: Date()
            )
            try await store.savePodcast(entity)
        }
        if let token = feedbackToken, !token.isEmpty {
            try await OptimisticMutation.attemptingRemote(
                { _ = try await self.client.feedback(tokens: [token]) },
                rollback: {
                    if var restored = try? await self.store.fetchPodcast(id: browseId) {
                        restored.subscribedAt = nil
                        try? await self.store.savePodcast(restored)
                    }
                }
            )
            return
        }
        guard let playlistId = try await podcastPlaylistId(browseId: browseId) else {
            throw NSError(domain: "MutationService", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Podcast playlist not found for \(browseId)"])
        }
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.podcastRater.ratePodcastPlaylist(playlistId: playlistId, rating: "LIKE") },
            rollback: {
                if var restored = try? await self.store.fetchPodcast(id: browseId) {
                    restored.subscribedAt = nil
                    try? await self.store.savePodcast(restored)
                }
            }
        )
    }

    public func unsubscribePodcast(browseId: String, channelId: String? = nil, feedbackToken: String? = nil) async throws {
        _ = channelId
        if var existing = try await store.fetchPodcast(id: browseId) {
            existing.subscribedAt = nil
            try await store.savePodcast(existing)
        }
        if let token = feedbackToken, !token.isEmpty {
            try await OptimisticMutation.attemptingRemote(
                { _ = try await self.client.feedback(tokens: [token]) },
                rollback: {
                    if var restored = try? await self.store.fetchPodcast(id: browseId) {
                        restored.subscribedAt = restored.subscribedAt ?? Date()
                        try? await self.store.savePodcast(restored)
                    }
                }
            )
            return
        }
        guard let playlistId = try await podcastPlaylistId(browseId: browseId) else {
            throw NSError(domain: "MutationService", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "Podcast playlist not found for \(browseId)"])
        }
        try await OptimisticMutation.attemptingRemote(
            { _ = try await self.podcastRater.ratePodcastPlaylist(playlistId: playlistId, rating: "INDIFFERENT") },
            rollback: {
                if var restored = try? await self.store.fetchPodcast(id: browseId) {
                    restored.subscribedAt = Date()
                    try? await self.store.savePodcast(restored)
                }
            }
        )
    }
}
