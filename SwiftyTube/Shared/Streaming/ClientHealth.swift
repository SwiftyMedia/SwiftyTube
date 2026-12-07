//
//  ClientHealth.swift
//  SwiftyTube
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import os

/// What a client's "not playable" reason means for the clients after it.
enum UnplayableKind: Equatable {
    /// The session is rate-limited ("This content isn't available, try
    /// again later", per the yt-dlp wiki). Every direct client gives the same
    /// answer for this video, so asking the rest only adds requests.
    case rateLimited
    /// YouTube no longer serves this client version at all ("YouTube is no
    /// longer supported in this application or device").
    case clientRetired
    case other

    init(reason: String) {
        let text = reason.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if text.contains("content isn't available"), text.contains("try again later") {
            self = .rateLimited
        } else if text.contains("no longer supported in this application") {
            self = .clientRetired
        } else {
            self = .other
        }
    }

    init(error: Error) {
        guard case StreamError.unplayable(let reason) = error else {
            self = .other
            return
        }
        self.init(reason: reason)
    }
}

/// Clients YouTube has said it no longer serves. The fallback loops skip
/// them for the rest of the process instead of asking on every song.
final class RetiredClients: Sendable {
    private let clients = OSAllocatedUnfairLock<Set<YouTubeClient>>(initialState: [])

    func contains(_ client: YouTubeClient) -> Bool {
        clients.withLock { $0.contains(client) }
    }

    func insert(_ client: YouTubeClient) {
        let added = clients.withLock { $0.insert(client).inserted }
        if added {
            SwiftyTubeLog.notice("\(client.clientName) v\(client.clientVersion) is retired; skipping it from now on")
        }
    }
}

/// Clients whose stream URLs passed the Range check recently. With
/// `FallbackPolicy.trustRecentlyValidatedClients` their URLs skip the check,
/// which takes a round trip off the start of every song. A reported failure
/// (`StreamFallback.streamFailed`) or a failed check ends the trust.
final class TrustedClients: Sendable {
    /// How long one passing check vouches for a client's URLs.
    static let window: Duration = .seconds(600)

    private let passedAt = OSAllocatedUnfairLock<[YouTubeClient: ContinuousClock.Instant]>(initialState: [:])

    func isTrusted(_ client: YouTubeClient) -> Bool {
        passedAt.withLock { passed in
            guard let last = passed[client] else { return false }
            return ContinuousClock.now - last < Self.window
        }
    }

    func passed(_ client: YouTubeClient) {
        passedAt.withLock { $0[client] = .now }
    }

    func failed(_ client: YouTubeClient) {
        passedAt.withLock { _ = $0.removeValue(forKey: client) }
    }

    func removeAll() {
        passedAt.withLock { $0.removeAll() }
    }
}

/// Per-resolve bookkeeping shared by the fallback loops.
struct ChainProgress {
    private let retired: RetiredClients
    private var rateLimited = false

    init(retired: RetiredClients) {
        self.retired = retired
    }

    /// Whether to skip `client` without asking it.
    func shouldSkip(_ client: YouTubeClient) -> Bool {
        if retired.contains(client) { return true }
        // Web clients use PoTokens and still answer while the direct ones
        // are rate-limited, so only direct clients are skipped.
        return rateLimited && !client.useWebPoTokens
    }

    /// Records what a failed client's answer says about the rest.
    mutating func note(_ error: Error, from client: YouTubeClient) {
        switch UnplayableKind(error: error) {
        case .rateLimited:
            if !rateLimited {
                SwiftyTubeLog.notice("\(client.clientName) says this session is rate-limited; skipping the other direct clients")
            }
            rateLimited = true
        case .clientRetired:
            retired.insert(client)
        case .other:
            break
        }
    }
}
