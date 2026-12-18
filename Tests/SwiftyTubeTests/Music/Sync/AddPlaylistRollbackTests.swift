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

/// Refuses the first edit after a pause, then accepts every edit
private final class FirstEditRefused: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var edits = 0
    nonisolated(unsafe) private static var firstArrived: CheckedContinuation<Void, Never>?

    static func reset() { lock.withLock { edits = 0 } }

    /// Returns once the first edit request is in flight
    static func waitForFirstEdit() async {
        await withCheckedContinuation { continuation in
            let arrived = lock.withLock { () -> Bool in
                if edits > 0 { return true }
                firstArrived = continuation
                return false
            }
            if arrived { continuation.resume() }
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let client else { return }
        let (first, waiter) = Self.lock.withLock { () -> (Bool, CheckedContinuation<Void, Never>?) in
            Self.edits += 1
            defer { Self.firstArrived = nil }
            return (Self.edits == 1, Self.firstArrived)
        }
        waiter?.resume()
        let response = HTTPURLResponse(url: url, statusCode: first ? 400 : 200, httpVersion: nil, headerFields: nil)!
        let answer = {
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data("{}".utf8))
            client.urlProtocolDidFinishLoading(self)
        }
        if first {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3, execute: answer)
        } else {
            answer()
        }
    }
}

private struct LookupFailed: Error {}

/// Keeps playlist map entries; everything else is a no-op
private actor MapStore: LibrarySyncStore {
    var entries: [String: SyncPlaylistEntry] = [:]
    let playlist: SyncPlaylist
    let failsLookup: Bool

    init(playlist: SyncPlaylist, existing: [SyncPlaylistEntry], failsLookup: Bool = false) {
        self.playlist = playlist
        self.failsLookup = failsLookup
        for entry in existing { entries[entry.songId] = entry }
    }

    func fetchPlaylist(id: String) async throws -> SyncPlaylist? {
        if failsLookup { throw LookupFailed() }
        return id == playlist.id ? playlist : nil
    }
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

    private let playlist = SyncPlaylist(id: "PLtarget", browseId: "VLPLtarget", name: "Target", isEditable: true, bookmarkedAt: nil)

    private func service(_ store: MapStore, protocolClass: AnyClass) -> MutationService {
        let client = InnerTubeClient(config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [protocolClass])
        return MutationService(client: client, store: store)
    }

    @Test("A failed playlist lookup stops the edit before anything is stored")
    func lookupFailure() async {
        let store = MapStore(playlist: playlist, existing: [], failsLookup: true)
        let service = service(store, protocolClass: OfflineProtocol.self)
        await #expect(throws: LookupFailed.self) {
            try await service.addPlaylistToPlaylist(playlistId: "PLtarget", sourcePlaylistId: "PLsource", songIds: ["a"])
        }
        await #expect(throws: LookupFailed.self) {
            try await service.addToPlaylist(playlistId: "PLtarget", songId: "a")
        }
        #expect(await store.entries.isEmpty)
    }

    @Test("Adding a song already in the playlist keeps it when YouTube refuses")
    func existingSongKept() async {
        let existing = SyncPlaylistEntry(playlistId: "PLtarget", songId: "kept", position: 3, setVideoId: "set-1")
        let store = MapStore(playlist: playlist, existing: [existing])
        await #expect(throws: (any Error).self) {
            try await service(store, protocolClass: OfflineProtocol.self).addToPlaylist(playlistId: "PLtarget", songId: "kept")
        }
        #expect(await store.entries["kept"] == existing)
    }

    @Test("Overlapping edits of one playlist run in turn, so a failed one can't undo the other's songs")
    func overlappingEdits() async throws {
        FirstEditRefused.reset()
        let store = MapStore(playlist: playlist, existing: [])
        let service = service(store, protocolClass: FirstEditRefused.self)
        let first = Task { try await service.addPlaylistToPlaylist(playlistId: "PLtarget", sourcePlaylistId: "PLone", songIds: ["shared"]) }
        // The second edit starts while the first is waiting on YouTube
        await FirstEditRefused.waitForFirstEdit()
        let second = Task { try await service.addPlaylistToPlaylist(playlistId: "PLtarget", sourcePlaylistId: "PLtwo", songIds: ["shared"]) }
        await #expect(throws: (any Error).self) { try await first.value }
        try await second.value
        #expect(await store.entries["shared"] != nil)
    }
}
