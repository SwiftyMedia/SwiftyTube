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
    /// "Sign in to confirm you're not a bot": YouTube distrusts this guest id or network.
    case botCheck
    /// "The page needs to be reloaded": a passing refusal; the same request usually works moments later
    case stalePage
    case other

    init(reason: String) {
        let text = reason.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if text.contains("content isn't available"), text.contains("try again later") {
            self = .rateLimited
        } else if text.contains("no longer supported in this application") {
            self = .clientRetired
        } else if text.contains("not a bot") {
            self = .botCheck
        } else if text.contains("page needs to be reloaded") {
            self = .stalePage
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

/// Clients that keep failing (errors, URLs that don't open; not YouTube's answers about a video) go last for a while
final class FailingClients: Sendable {
    static let failuresBeforeCooldown = 2
    static let cooldown: Duration = .seconds(120)
    /// A URL that didn't open says more about the client than an error does
    static let rejectedURLCooldown: Duration = .seconds(600)
    /// Failures older than this are forgotten, so a client isn't demoted forever
    static let memory: Duration = .seconds(600)

    private struct Health {
        var consecutiveFailures: Int
        var lastFailure: ContinuousClock.Instant
        var cooldownUntil: ContinuousClock.Instant
    }

    private let health = OSAllocatedUnfairLock<[YouTubeClient: Health]>(initialState: [:])
    private let now: @Sendable () -> ContinuousClock.Instant

    init(now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    func isCoolingDown(_ client: YouTubeClient) -> Bool {
        let now = now()
        return health.withLock { $0[client].map { now < $0.cooldownUntil } ?? false }
    }

    /// The chain in its own order, with clients cooling down moved to the end
    func ordered(_ chain: [FallbackClient]) -> [FallbackClient] {
        // One snapshot, so a cooldown starting or ending meanwhile can't drop or repeat a client
        let now = now()
        let coolingClients = health.withLock { health in
            Set(chain.map(\.client).filter { client in health[client].map { now < $0.cooldownUntil } ?? false })
        }
        guard !coolingClients.isEmpty else { return chain }
        let (cooling, ready) = (chain.filter { coolingClients.contains($0.client) }, chain.filter { !coolingClients.contains($0.client) })
        guard !ready.isEmpty else { return chain }
        SwiftyTubeLog.debug("Trying \(cooling.map(\.client.clientName).joined(separator: ", ")) last after repeated failures")
        return ready + cooling
    }

    func succeeded(_ client: YouTubeClient) {
        health.withLock { _ = $0.removeValue(forKey: client) }
    }

    func failed(_ client: YouTubeClient, urlRejected: Bool = false) {
        let now = now()
        let startedCooldown = health.withLock { health -> Bool in
            var entry = health[client].flatMap { now - $0.lastFailure < Self.memory ? $0 : nil }
                ?? Health(consecutiveFailures: 0, lastFailure: now, cooldownUntil: now)
            entry.consecutiveFailures += 1
            entry.lastFailure = now
            let cooldown: Duration? = urlRejected ? Self.rejectedURLCooldown
                : entry.consecutiveFailures >= Self.failuresBeforeCooldown ? Self.cooldown : nil
            let wasCooling = now < entry.cooldownUntil
            if let cooldown { entry.cooldownUntil = max(entry.cooldownUntil, now + cooldown) }
            health[client] = entry
            return !wasCooling && now < entry.cooldownUntil
        }
        if startedCooldown {
            SwiftyTubeLog.notice("\(client.clientName) keeps failing; trying it last for a while")
        }
    }

    /// A URL that didn't open: a bad URL is the client's doing, a busy or unreachable server counts once, a cancelled check not at all
    func failed(_ client: YouTubeClient, after check: StreamCheck) {
        switch check {
        case .opens: return
        case .refused(let status) where Self.badURLStatuses.contains(status): failed(client, urlRejected: true)
        case .refused: failed(client)
        case .unreachable: if !Task.isCancelled { failed(client) }
        }
    }

    /// Answers that condemn the URL itself (0: not a URL at all); 429 and 5xx are googlevideo's own trouble
    static let badURLStatuses: Set<Int> = [0, 403, 404, 410]

    func removeAll() {
        health.withLock { $0.removeAll() }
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

    /// YouTube's answer about the video, or a resolve that was cancelled, isn't the client failing
    static func saysNothingAboutClient(_ error: Error) -> Bool {
        if case StreamError.unplayable = error { return true }
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    /// Records what a failed client's answer says about the rest, and about the client itself
    mutating func note(_ error: Error, from client: YouTubeClient, failing: FailingClients? = nil) {
        if !Self.saysNothingAboutClient(error) { failing?.failed(client) }
        switch UnplayableKind(error: error) {
        case .rateLimited:
            if !rateLimited {
                SwiftyTubeLog.notice("\(client.clientName) says this session is rate-limited; skipping the other direct clients")
            }
            rateLimited = true
        case .clientRetired:
            retired.insert(client)
        case .botCheck, .stalePage, .other:
            break
        }
    }
}
