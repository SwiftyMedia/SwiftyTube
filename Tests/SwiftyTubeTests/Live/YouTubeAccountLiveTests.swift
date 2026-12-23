//
//  YouTubeAccountLiveTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite(
    "YouTube account live",
    .enabled(if: LiveYouTubeConfig.isConfigured),
    .serialized
)
@MainActor
struct YouTubeAccountLiveTests {
    private func session() async throws -> (InnerTubeClient, LiveYouTubeConfig) {
        try await LiveYouTubeSession.shared.authenticatedClient()
    }

    @Test("Account menu reports the signed-in account")
    func accountMenu() async throws {
        let (client, _) = try await session()
        let info = try await client.accountInfo()
        #expect(!info.name.isEmpty)
        #expect(info.name != "Guest")
    }

    @Test("Authenticated YouTube Music home returns contents")
    func home() async throws {
        let (client, _) = try await session()
        let json = try await client.browseNode(browseId: "FEmusic_home")
        #expect(json["contents"] != nil)
    }

    @Test("Library podcast shelf parses")
    func libraryPodcasts() async throws {
        let (client, _) = try await session()
        let service = LibrarySyncService(client: client, store: MockSyncStore())
        let ids = try await service.syncSubscribedPodcasts()
        // The shelf can legitimately be empty; the parse must at least not throw.
        print("LIVE PODCASTS: \(ids.count) subscribed show(s)")
        for id in ids.sorted() {
            #expect(id.hasPrefix("MPSP") || id == "VLRDPN" || id == "VLSE" || id.hasPrefix("VL"))
        }
    }

    @Test("Watch history lists rows with remove tokens")
    func watchHistory() async throws {
        let (client, _) = try await session()
        // FEhistory is a main-YouTube surface; the session client is .music.
        let ytClient = InnerTubeClient(config: .youtube, auth: await client.currentAuth())
        let page = try await ytClient.history(client: .web)
        #expect(!page.items.isEmpty)
        #expect(page.items.contains { $0.removeToken != nil })
    }

    @Test("Music history lists date sections with remove tokens")
    func musicWatchHistory() async throws {
        let (client, _) = try await session()
        let page = try await client.musicHistory()
        #expect(!page.sections.isEmpty)
        #expect(page.sections.contains { $0.items.contains { $0.removeToken != nil } })
    }

    @Test("Podcast subscribe/unsubscribe round trip saves and removes the show")
    func podcastRoundTrip() async throws {
        let (client, config) = try await session()
        let showId = config.resolvedPodcastBrowseId
        let playlistId = try #require(MutationService.podcastPlaylistId(fromBrowseId: showId))

        // The library shelf is authoritative for membership; the show header
        // tells us whether we need to restore the original state.
        let beforeJSON = try await client.browseNode(browseId: showId)
        let wasSubscribed: Bool
        if let headerState = Self.headerIsSubscribed(beforeJSON) {
            wasSubscribed = headerState
        } else {
            wasSubscribed = try await libraryContains(showId, client: client)
        }
        print("LIVE PODCAST: \(showId) -> \(playlistId), before=\(wasSubscribed)")

        let mutations = MutationService(client: client, store: MockSyncStore())

        if wasSubscribed {
            try await mutations.unsubscribePodcast(browseId: showId)
            let removed = try await waitForLibraryMembership(showId, expected: false, client: client)
            #expect(removed)
        }

        try await mutations.subscribePodcast(
            browseId: showId,
            name: "The Rest Is History"
        )
        let saved = try await waitForLibraryMembership(showId, expected: true, client: client)
        #expect(saved)

        try await mutations.unsubscribePodcast(browseId: showId)
        let cleared = try await waitForLibraryMembership(showId, expected: false, client: client)
        #expect(cleared)

        if wasSubscribed {
            try await mutations.subscribePodcast(browseId: showId, name: "The Rest Is History")
            let restored = try await waitForLibraryMembership(showId, expected: true, client: client)
            #expect(restored)
        }
    }

    // MARK: - Helpers

    private func libraryContains(_ showId: String, client: InnerTubeClient) async throws -> Bool {
        let service = LibrarySyncService(client: client, store: MockSyncStore())
        return try await service.syncSubscribedPodcasts().contains(showId)
    }

    private func waitForLibraryMembership(
        _ showId: String,
        expected: Bool,
        client: InnerTubeClient,
        timeout: TimeInterval = 20
    ) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await libraryContains(showId, client: client) == expected {
                return true
            }
            try await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }

    /// `toggleButtonRenderer.isToggled` (header save button) or the matching
    /// menu toggle. Returns nil when the response carries no subscription
    /// signal at all.
    private static func headerIsSubscribed(_ page: JSONNode) -> Bool? {
        var found: Bool?
        var stack: [Any] = [page.dictionary ?? [:]]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let toggle = dict["toggleButtonRenderer"] as? [String: Any],
                   let toggled = toggle["isToggled"] as? Bool {
                    found = toggled
                } else if let subscribe = dict["subscribeButtonRenderer"] as? [String: Any],
                          let subscribed = subscribe["subscribed"] as? Bool {
                    found = subscribed
                } else if let toggle = dict["toggleMenuServiceItemRenderer"] as? [String: Any],
                          let toggled = toggle["isToggled"] as? Bool {
                    found = toggled
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        return found
    }
}

extension YouTubeAccountLiveTests {
    @Test("recordWatch round trip on 14yCOYIHTBY")
    func recordWatchRoundTrip() async throws {
        let (client, _) = try await session()
        let ytClient = InnerTubeClient(config: .youtube, auth: await client.currentAuth())
        let videoId = "14yCOYIHTBY"

        var page = try await ytClient.history(client: .web)
        var hit = page.items.first { $0.video.videoId == videoId }
        if hit == nil {
            try await ytClient.recordWatch(videoId: videoId, client: .web)
            try await Task.sleep(for: .seconds(5))
            page = try await ytClient.history(client: .web)
            hit = page.items.first { $0.video.videoId == videoId }
        }
        guard var hit else {
            Issue.record("\(videoId) still missing after recordWatch")
            return
        }
        print("pre: \(hit.video.title) token=\(hit.removeToken != nil)")

        // full cycle: remove -> recordWatch -> back in history
        try await ytClient.removeFromHistory(hit, client: .web)
        try await Task.sleep(for: .seconds(3))
        page = try await ytClient.history(client: .web)
        print("after remove: hit=\(page.items.contains { $0.video.videoId == videoId })")

        try await ytClient.recordWatch(videoId: videoId, client: .web)
        try await Task.sleep(for: .seconds(5))
        page = try await ytClient.history(client: .web)
        hit = try #require(page.items.first { $0.video.videoId == videoId })
        print("after recordWatch: \(hit.video.title) token=\(hit.removeToken != nil)")
        #expect(hit.removeToken != nil)
    }
}

extension YouTubeAccountLiveTests {
    @Test("music/get_queue returns parseable queue")
    func musicQueue() async throws {
        let (client, _) = try await session()
        // get_queue needs a playlist/radio context — videoId alone 400s.
        let json = try await client.musicQueueNode(
            videoId: "14yCOYIHTBY", playlistId: "RD14yCOYIHTBY", client: .webRemix
        )
        let queue = YouTubeMusicQueueParser.queue(in: json)
        print("queue items=\(queue.items.count) autoplay=\(queue.autoplay.count) cont=\(queue.continuation != nil)")
        #expect(!queue.items.isEmpty)
    }

    @Test("music/get_search_suggestions returns rows")
    func musicSuggestions() async throws {
        let (client, _) = try await session()
        let json = try await client.musicSearchSuggestionsNode(query: "daft", client: .webRemix)
        let suggestions = YouTubeMusicSearchParser.suggestions(in: json)
        print("suggestions=\(suggestions.count)")
        #expect(!suggestions.isEmpty)
        #expect(suggestions.allSatisfy { !$0.query.isEmpty })
    }

    @Test("Filtered music search (songs) returns shelf rows")
    func musicFilteredSearch() async throws {
        let (client, _) = try await session()
        let json = try await client.musicSearchNode(
            query: "daft punk", filter: .songs, client: .webRemix
        )
        let shelves = YouTubeMusicShelfParser.songShelves(in: json)
        let songs = YouTubeMusicShelfParser.songs(in: json)
        print("filtered search shelves=\(shelves.count) songs=\(songs.count)")
        #expect(!songs.isEmpty)
    }

    @Test("recordWatchTime fires the watchtime beacon")
    func watchTimeBeacon() async throws {
        let (client, _) = try await session()
        try await client.recordWatchTime(videoId: "14yCOYIHTBY", watchedSeconds: 15, client: .webRemix)
    }

    @Test("recordWatchAndTime writes FEmusic_history (watchtime alone does not)")
    func watchAndTimeWritesHistory() async throws {
        let (client, _) = try await session()
        func hasHistory(_ id: String) async throws -> Bool {
            try await client.musicHistory().sections
                .flatMap(\.items).contains { $0.song.videoId == id }
        }
        func removeHistory(_ id: String) async throws {
            let page = try await client.musicHistory()
            for item in page.sections.flatMap(\.items) where item.song.videoId == id {
                try await client.removeFromMusicHistory(item)
            }
        }

        // Pick a song absent from this account's music history.
        let candidates = ["VPu5CBHEh5M", "9EpzlFc2aIQ", "e4Ev4t4m8Ek", "fSUD3hQ0Lj4"]
        var videoId: String?
        for id in candidates where try await !hasHistory(id) { videoId = id; break }
        guard let videoId else {
            print("all candidates already in history — skipping")
            return
        }

        try await client.recordWatchAndTime(videoId: videoId, watchedSeconds: 20, client: .webRemix)
        try await Task.sleep(for: .seconds(3))
        #expect(try await hasHistory(videoId))
        try await removeHistory(videoId) // don't pollute the account
    }
}
