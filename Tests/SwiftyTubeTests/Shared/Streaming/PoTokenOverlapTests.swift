//
//  PoTokenOverlapTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers `/player` with one direct audio format and notes when it was asked.
private final class StubPlayer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requestedAt: [ContinuousClock.Instant] = []

    static func reset() { lock.withLock { requestedAt = [] } }
    static var requests: [ContinuousClock.Instant] { lock.withLock { requestedAt } }

    static let body = Data("""
    {"playabilityStatus":{"status":"OK"},
     "streamingData":{"expiresInSeconds":"21540","adaptiveFormats":[{"itag":251,
       "url":"https://rr1---sn-x.googlevideo.com/videoplayback?itag=251&clen=900000",
       "mimeType":"audio/webm; codecs=\\"opus\\"","bitrate":136544,
       "audioQuality":"AUDIO_QUALITY_MEDIUM","audioChannels":2}]},
     "videoDetails":{"videoId":"abcdefghijk","title":"t","author":"a","lengthSeconds":"200"}}
    """.utf8)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        Self.lock.withLock { Self.requestedAt.append(.now) }
        let isPlayer = url.path.hasSuffix("/player")
        let response = HTTPURLResponse(url: url, statusCode: isPlayer ? 200 : 404, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: isPlayer ? Self.body : Data())
        client.urlProtocolDidFinishLoading(self)
    }
}

private actor MintLog {
    private(set) var finishedAt: ContinuousClock.Instant?
    func finish() { finishedAt = .now }
}

@Suite("PoToken overlap", .serialized)
struct PoTokenOverlapTests {
    private static let policy = FallbackPolicy(
        useCache: false,
        storeInCache: false,
        validateStreams: false,
        expiredCacheFallback: false,
        preferAAC: false
    )

    @Test("A web client's /player request does not wait for the PoToken mint; the stream URL still gets &pot=")
    func playerRequestOverlapsMinting() async throws {
        StubPlayer.reset()
        let innerTube = InnerTubeClient(config: .music, auth: .guest, protocolClasses: [StubPlayer.self])
        let mint = MintLog()
        let providers = StreamResolveProviders(poTokenProvider: { _ in
            try? await Task.sleep(nanoseconds: 300_000_000)
            await mint.finish()
            return PoTokenResult(playerRequestPoToken: "player-token", streamingDataPoToken: "gvs/token+1")
        })
        let request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [FallbackClient(client: .webRemix, skipValidation: true)],
            policy: Self.policy
        )

        let result = try await StreamFallback.resolveFirstValid(
            request,
            using: innerTube,
            cache: StreamCache(),
            providers: providers
        )

        let asked = try #require(StubPlayer.requests.first)
        let minted = try #require(await mint.finishedAt)
        #expect(asked < minted)
        #expect(result.streamUrl.hasSuffix("&pot=gvs%2Ftoken%2B1"))
    }

    @Test("Direct clients never wait for the PoToken mint")
    func directClientIgnoresMint() async throws {
        StubPlayer.reset()
        let innerTube = InnerTubeClient(config: .music, auth: .guest, protocolClasses: [StubPlayer.self])
        let providers = StreamResolveProviders(poTokenProvider: { _ in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return PoTokenResult(playerRequestPoToken: "p", streamingDataPoToken: "s")
        })
        let clock = ContinuousClock()
        let started = clock.now
        var options = StreamResolveOptions.default
        options.pendingStreamingDataPoToken = {
            await providers.poTokenProvider?("abcdefghijk")?.streamingDataPoToken
        }
        let result = try await StreamResolver.resolve(
            videoId: "abcdefghijk",
            client: .iOS,
            using: innerTube,
            options: options,
            providers: providers
        )
        #expect(clock.now - started < .seconds(1))
        #expect(!result.streamUrl.contains("pot="))
    }
}
