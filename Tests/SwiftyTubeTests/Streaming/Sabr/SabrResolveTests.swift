//
//  SabrResolveTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import os
import Testing

@testable import SwiftyTube

@Suite("SABR resolve")
struct SabrResolveTests {
    @Test("Downloads never take the SABR path, so no /player request goes out")
    func downloadsSkipSabr() async throws {
        // A request would reach the stub, whose 404 makes the call throw
        let innerTube = InnerTubeClient(config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [SabrStub.self])
        let asked = OSAllocatedUnfairLock(initialState: false)
        var providers = StreamResolveProviders.none
        providers.signatureTimestamp = {
            asked.withLock { $0 = true }
            return nil
        }
        let result = try await StreamFallback.resolveSabr(
            videoId: "dQw4w9WgXcQ", using: innerTube, options: StreamResolveOptions(forDownload: true), providers: providers
        )
        #expect(result == nil)
        #expect(!asked.withLock { $0 })
    }

    @Test("A late token comes from the pending prefetch, and from the provider when the prefetch has none")
    func lateTokenSources() async throws {
        let asked = OSAllocatedUnfairLock<[String]>(initialState: [])
        let provider: @Sendable (String) async -> PoTokenResult? = { videoId in
            asked.withLock { $0.append(videoId) }
            return PoTokenResult(playerRequestPoToken: "player", streamingDataPoToken: "minted")
        }

        let shared = try #require(StreamFallback.sabrLatePoToken(videoId: "abc", pending: { "prefetched" }, provider: provider))
        #expect(await shared() == "prefetched")
        #expect(asked.withLock { $0 }.isEmpty)

        // The chain cancelled its prefetch, which now answers nil
        let cancelled = try #require(StreamFallback.sabrLatePoToken(videoId: "abc", pending: { nil }, provider: provider))
        #expect(await cancelled() == "minted")
        #expect(asked.withLock { $0 } == ["abc"])

        let providerOnly = try #require(StreamFallback.sabrLatePoToken(videoId: "xyz", pending: nil, provider: provider))
        #expect(await providerOnly() == "minted")
        #expect(asked.withLock { $0 } == ["abc", "xyz"])

        let pendingOnly = try #require(StreamFallback.sabrLatePoToken(videoId: "abc", pending: { nil }, provider: nil))
        #expect(await pendingOnly() == nil)
        #expect(StreamFallback.sabrLatePoToken(videoId: "abc", pending: nil, provider: nil) == nil)
    }
}
