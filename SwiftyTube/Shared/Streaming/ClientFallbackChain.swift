//
//  ClientFallbackChain.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Wrapper for a YouTubeClient with validation skip flag.
public struct FallbackClient: Sendable, Hashable {
    public let client: YouTubeClient
    public let skipValidation: Bool

    public init(client: YouTubeClient, skipValidation: Bool) {
        self.client = client
        self.skipValidation = skipValidation
    }
}

/// Clients to try in order; first valid URL wins.
public enum ClientFallbackChain: Sendable {
    /// Direct-URL clients first, token-backed web clients last.
    private static let direct: [FallbackClient] = [
        FallbackClient(client: .visionOS, skipValidation: false),
        FallbackClient(client: .androidVr1_65_10, skipValidation: false),
        FallbackClient(client: .androidVr1_61_48, skipValidation: false),
        FallbackClient(client: .androidVr1_43_32, skipValidation: false),
        FallbackClient(client: .tvHtml5SimplyEmbedded, skipValidation: false),
        FallbackClient(client: .iOS, skipValidation: true),
        FallbackClient(client: .tvHtml5, skipValidation: false),
        FallbackClient(client: .mobile, skipValidation: false)
    ]

    /// Fallback chain for YouTube Music playback.
    public static var preferred: [FallbackClient] {
        direct + [FallbackClient(client: .webRemix, skipValidation: true)]
    }

    /// Fallback chain for main-YouTube playback.
    public static var youtube: [FallbackClient] {
        direct + [FallbackClient(client: .web, skipValidation: true)]
    }

    /// Same order for downloads (validation stays on).
    public static var forDownload: [FallbackClient] { preferred }

    /// Uploaded tracks only play for their signed-in owner through the web client
    public static var uploads: [FallbackClient] {
        [FallbackClient(client: .webRemix, skipValidation: true)]
    }
}

extension Array where Element == FallbackClient {
    /// A direct (non-web) client is in the chain; those return no streams
    /// for a guest without visitor data.
    var needsVisitorData: Bool {
        contains { !$0.client.useWebPoTokens }
    }
}
