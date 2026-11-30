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
        let json = try await client.browse(browseId: "FEmusic_home")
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

    @Test("Podcast subscribe/unsubscribe round trip saves and removes the show")
    func podcastRoundTrip() async throws {
        let (client, config) = try await session()
        let showId = config.resolvedPodcastBrowseId
        let playlistId = try #require(MutationService.podcastPlaylistId(fromBrowseId: showId))

        // The library shelf is authoritative for membership; the show header
        // tells us whether we need to restore the original state.
        let beforeJSON = try await client.browse(browseId: showId)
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
    private static func headerIsSubscribed(_ value: Any) -> Bool? {
        var found: Bool?
        var stack: [Any] = [value]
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
