//
//  AddPlaylistRollbackTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Fails every request, so the remote edit always throws
private final class OfflineProtocol: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

/// Keeps playlist map entries; everything else is a no-op
private actor MapStore: LibrarySyncStore {
    var entries: [String: SyncPlaylistEntry] = [:]
    let playlist: SyncPlaylist

    init(playlist: SyncPlaylist, existing: [SyncPlaylistEntry]) {
        self.playlist = playlist
        for entry in existing { entries[entry.songId] = entry }
    }

    func fetchPlaylist(id: String) async throws -> SyncPlaylist? { id == playlist.id ? playlist : nil }
    func insertMapIgnoringConflicts(_ entry: SyncPlaylistEntry) async throws {
        if entries[entry.songId] == nil { entries[entry.songId] = entry }
    }
    func fetchMapEntry(playlistId: String, songId: String) async throws -> SyncPlaylistEntry? { entries[songId] }
    func deleteMapEntry(playlistId: String, songId: String) async throws { entries[songId] = nil }

    func applyArtistSync(items: [ParsedArtist]) async throws -> Set<String> { [] }
    func applyPlaylistSync(items: [ParsedPlaylist]) async throws -> Set<String> { [] }
    func applyAlbumSync(items: [ParsedAlbum]) async throws -> Set<String> { [] }
    func applyPodcastSync(items: [ParsedPodcast]) async throws -> Set<String> { [] }
    func likedPlaylistSongIdsOrdered(playlistId: String) async throws -> [String] { [] }
    func mirrorLikedSongs(orderedIds: [String], baseDate: Date) async throws {}
    func unmarkStaleLikedSongs(excluding ids: Set<String>, graceCutoff: Date) async throws {}
    func deletePlaylistRows(playlistId: String) async throws {}
    func savePlaylist(_ playlist: SyncPlaylist) async throws {}
    func insertOrReplacePlaylist(_ playlist: SyncPlaylist) async throws -> SyncPlaylist { playlist }
    func deletePlaylist(id: String) async throws {}
    func deleteMapsForPlaylist(playlistId: String) async throws {}
    func fetchSong(id: String) async throws -> SyncSong? { nil }
    func saveSong(_ song: SyncSong) async throws {}
    func insertSongIgnoringConflicts(_ song: SyncSong) async throws {}
    func fetchOrphanSongIds() async throws -> [String] { [] }
    func fetchArtist(id: String) async throws -> SyncArtist? { nil }
    func saveArtist(_ artist: SyncArtist) async throws {}
    func fetchAlbum(id: String) async throws -> SyncAlbum? { nil }
    func saveAlbum(_ album: SyncAlbum) async throws {}
    func fetchPodcast(id: String) async throws -> SyncPodcast? { nil }
    func savePodcast(_ podcast: SyncPodcast) async throws {}
}

@Suite("Adding a playlist to a playlist")
struct AddPlaylistRollbackTests {
    @Test("A failed remote edit removes only the songs it added")
    func rollbackKeepsExistingSongs() async throws {
        let playlist = SyncPlaylist(id: "PLtarget", browseId: "VLPLtarget", name: "Target", isEditable: true, bookmarkedAt: nil)
        let existing = SyncPlaylistEntry(playlistId: "PLtarget", songId: "kept", position: 3, setVideoId: "set-1")
        let store = MapStore(playlist: playlist, existing: [existing])
        let client = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [OfflineProtocol.self]
        )
        let service = MutationService(client: client, store: store)

        await #expect(throws: (any Error).self) {
            try await service.addPlaylistToPlaylist(playlistId: "PLtarget", sourcePlaylistId: "PLsource", songIds: ["kept", "new"])
        }
        let entries = await store.entries
        #expect(entries["kept"] == existing)
        #expect(entries["new"] == nil)
    }
}
