//
//  PodcastSubscriptionTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Podcast subscriptions")
struct PodcastSubscriptionTests {
    /// Show id taken from a real Trop session log.
    private let restIsHistory = "MPSPPLEbAHi3fZpuEyBOPtr158TY-FW7P1l4Fg"
    private let restIsHistoryPlaylist = "PLEbAHi3fZpuEyBOPtr158TY-FW7P1l4Fg"

    @Test("MPSP show id converts to the backing PL playlist id")
    func convertsShowId() {
        #expect(MutationService.podcastPlaylistId(fromBrowseId: restIsHistory) == restIsHistoryPlaylist)
        #expect(
            MutationService.podcastPlaylistId(
                fromBrowseId: "MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
            ) == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
        )
        #expect(
            MutationService.podcastPlaylistId(
                fromBrowseId: "MPSPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
            ) == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
        )
        #expect(MutationService.podcastPlaylistId(fromBrowseId: "PLfoo") == nil)
        #expect(MutationService.podcastPlaylistId(fromBrowseId: "MPSPfoo") == nil)
    }

    @Test("Real podcast header exposes the show playlist through its save toggle")
    func parsesHeaderLikeEndpoint() {
        // Trimmed from a live music.youtube.com browse response for
        // MPSPPLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T.
        let json: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [[
                                        "musicResponsiveHeaderRenderer": [
                                            "title": ["runs": [["text": "The Joe Rogan Experience"]]],
                                            "buttons": [
                                                [
                                                    "menuRenderer": [
                                                        "items": [[
                                                            "toggleMenuServiceItemRenderer": [
                                                                "isToggled": false,
                                                                "toggledServiceEndpoint": [
                                                                    "likeEndpoint": [
                                                                        "status": "INDIFFERENT",
                                                                        "target": [
                                                                            "playlistId": "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
                                                                        ]
                                                                    ]
                                                                ]
                                                            ]
                                                        ]]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]]
                                ]
                            ]
                        ]
                    ]]
                ]
            ]
        ]

        #expect(
            MutationService.podcastPlaylistId(in: .converted(json))
                == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
        )
    }

    @Test("Canonical microformat URL resolves the show playlist")
    func parsesCanonicalURL() {
        let json: [String: Any] = [
            "microformat": [
                "microformatDataRenderer": [
                    "urlCanonical": "https://music.youtube.com/playlist?list=PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
                ]
            ]
        ]
        #expect(
            MutationService.podcastPlaylistId(in: .converted(json))
                == "PLk1Sqn_f33KuWf3tW9BBe_4TP7x8l0m3T"
        )
    }

    @Test("An album page's playlist is its own, never one listed under More by", arguments: [true, false])
    func albumIgnoresOtherAlbums(hasURL: Bool) {
        func save(_ id: String) -> String { #"{"menu": {"likeEndpoint": {"target": {"playlistId": "\#(id)"}}}}"# }
        let url = hasURL ? "https://music.youtube.com/playlist?list=OLAKown" : ""
        let page = jsonNode(#"""
        {"contents": {"twoColumnBrowseResultsRenderer": {
          "secondaryContents": {"sectionListRenderer": {"contents": [\#(save("OLAKother"))]}},
          "tabs": [{"tabRenderer": {"content": {"sectionListRenderer": {"contents": [\#(save("OLAKown"))]}}}}]
        }}, "microformat": {"microformatDataRenderer": {"urlCanonical": "\#(url)"}}}
        """#)
        #expect(MutationService.albumPlaylistId(in: page) == "OLAKown")
    }

    @Test("A page without a podcast playlist resolves to nil")
    func rejectsNonPodcastPages() {
        let json: [String: Any] = [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [[
                        "tabRenderer": [
                            "content": [
                                "sectionListRenderer": [
                                    "contents": [[
                                        "musicShelfRenderer": [
                                            "contents": [[
                                                "musicResponsiveListItemRenderer": [
                                                    "playlistItemData": ["videoId": "dQw4w9WgXcQ"]
                                                ]
                                            ]]
                                        ]
                                    ]]
                                ]
                            ]
                        ]
                    ]]
                ]
            ]
        ]
        #expect(MutationService.podcastPlaylistId(in: .converted(json)) == nil)
    }

    @Test("Subscribe and unsubscribe rate the show playlist, never a channel")
    func ratesThePlaylist() async throws {
        let spy = PodcastRatingSpy()
        let service = MutationService(
            client: InnerTubeClient(config: .music),
            store: MockSyncStore(),
            podcastRater: spy
        )

        try await service.subscribePodcast(browseId: restIsHistory, name: "The Rest Is History")
        try await service.unsubscribePodcast(browseId: restIsHistory)

        let calls = await spy.calls
        #expect(calls.count == 2)
        #expect(calls.first?.playlistId == restIsHistoryPlaylist)
        #expect(calls.first?.rating == "LIKE")
        #expect(calls.last?.playlistId == restIsHistoryPlaylist)
        #expect(calls.last?.rating == "INDIFFERENT")
    }
}

private actor PodcastRatingSpy: PodcastRatingTransport {
    struct Call: Sendable, Equatable {
        let playlistId: String
        let rating: String
    }

    private(set) var calls: [Call] = []

    func ratePodcastPlaylist(playlistId: String, rating: String) async throws -> [String: Any] {
        calls.append(Call(playlistId: playlistId, rating: rating))
        return [:]
    }
}
