//
//  LiveYouTubeConfig.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

@testable import SwiftyTube

struct LiveYouTubeConfig: Codable, Sendable {
    /// Raw cookie string exported from a signed-in browser session
    /// (`document.cookie` on youtube.com, or the full `cookie:` request
    /// header). Must include SAPISID or __Secure-3PSAPISID.
    var cookie: String?

    /// Podcast to exercise for the subscribe/unsubscribe round trip.
    /// Defaults to the show from the Trop repro log.
    var podcastBrowseId: String?

    /// `X-Goog-AuthUser` index of the exported account in a multi-login
    /// browser profile. Required when the cookie belongs to a non-default
    /// account — mutations return 401 UNAUTHENTICATED without it.
    var authUser: Int?

    static let defaultPodcastBrowseId = "MPSPPLEbAHi3fZpuEyBOPtr158TY-FW7P1l4Fg"

    var resolvedPodcastBrowseId: String {
        if let podcastBrowseId, !podcastBrowseId.isEmpty {
            return podcastBrowseId
        }
        return Self.defaultPodcastBrowseId
    }

    var hasCredentials: Bool {
        !(cookie?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    static var isConfigured: Bool {
        (try? load().hasCredentials) == true
    }

    static var directory: URL {
        // Keep credentials outside the SwiftPM test target so they are never
        // treated as target resources.
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Live
            .deletingLastPathComponent() // SwiftyTubeTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root
            .appendingPathComponent(".live-tests")
    }

    /// Path to the local credentials file. Paste a raw cookie string
    /// (`name=value; name=value; ...`) straight into it — no JSON needed.
    /// A JSON object is still accepted for advanced options like
    /// `podcastBrowseId`.
    static var configURL: URL {
        directory.appendingPathComponent("live-config.json")
    }

    static func load() throws -> LiveYouTubeConfig {
        var config = LiveYouTubeConfig()
        if let raw = try? String(contentsOf: configURL, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = trimmed.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(LiveYouTubeConfig.self, from: data),
               decoded.hasCredentials || decoded.podcastBrowseId != nil {
                config = decoded
            } else if !trimmed.isEmpty, !trimmed.hasPrefix("{") {
                config.cookie = trimmed
            }
        }

        let env = ProcessInfo.processInfo.environment
        if let value = env["YOUTUBE_LIVE_COOKIE"] ?? env["YOUTUBE_COOKIE"] {
            config.cookie = value
        }
        if let value = env["YOUTUBE_LIVE_PODCAST_ID"] {
            config.podcastBrowseId = value
        }
        return config
    }
}
