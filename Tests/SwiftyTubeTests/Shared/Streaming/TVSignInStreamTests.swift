//
//  TVSignInStreamTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import os
import Testing

@testable import SwiftyTube

/// Answers `/player`: a signed-in TV request gets `tvBitrate`, everything else 136 kbps Opus
private final class StubTVPlayer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bitrate = 256_000
    nonisolated(unsafe) private static var delay: TimeInterval = 0
    nonisolated(unsafe) private static var chainFails = false
    nonisolated(unsafe) private static var bearers: [String] = []

    static func reset(tvBitrate: Int, tvDelay: TimeInterval = 0, chainFails: Bool = false) {
        lock.withLock {
            bitrate = tvBitrate
            delay = tvDelay
            self.chainFails = chainFails
            bearers = []
        }
    }

    static var authorizations: [String] { lock.withLock { bearers } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let bearer = request.value(forHTTPHeaderField: "Authorization").flatMap { $0.hasPrefix("Bearer ") ? $0 : nil }
        struct Setup { let bitrate: Int, delay: TimeInterval, chainFails: Bool }
        let setup = Self.lock.withLock { () -> Setup in
            if let bearer { Self.bearers.append(bearer) }
            return Setup(bitrate: Self.bitrate, delay: Self.delay, chainFails: Self.chainFails)
        }
        let (tvBitrate, tvDelay, chainFails) = (setup.bitrate, setup.delay, setup.chainFails)
        let format = bearer == nil
            ? #"{"itag":251,"url":"https://stub.test/251","mimeType":"audio/webm; codecs=\"opus\"","bitrate":136544}"#
            : #"{"itag":141,"url":"https://stub.test/141","mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":\#(tvBitrate)}"#
        let body = bearer == nil && chainFails ? Data("not json".utf8) : Data("""
        {"playabilityStatus":{"status":"OK"},"streamingData":{"expiresInSeconds":"21540","adaptiveFormats":[\(format)]},
         "videoDetails":{"videoId":"abcdefghijk","title":"t","author":"a","lengthSeconds":"200"}}
        """.utf8)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let answer = {
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: body)
            client.urlProtocolDidFinishLoading(self)
        }
        if bearer != nil, tvDelay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + tvDelay, execute: answer)
        } else {
            answer()
        }
    }
}

/// Holds its waiters, cancelled or not, until opened
private final class StuckGate: Sendable {
    private let waiters = OSAllocatedUnfairLock<(open: Bool, list: [CheckedContinuation<Void, Never>])>(initialState: (false, []))

    func wait() async -> String? {
        await withCheckedContinuation { continuation in
            let isOpen = waiters.withLock { state -> Bool in
                if !state.open { state.list.append(continuation) }
                return state.open
            }
            if isOpen { continuation.resume() }
        }
        return nil
    }

    func open() {
        let list = waiters.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.open = true
            defer { state.list = [] }
            return state.list
        }
        list.forEach { $0.resume() }
    }
}

/// Collects the itags the app is told about
private final class ReportedFormats: Sendable {
    private let itags = OSAllocatedUnfairLock<[Int]>(initialState: [])
    var all: [Int] { itags.withLock { $0 } }
    func add(_ itag: Int) { itags.withLock { $0.append(itag) } }
}

@Suite("TV sign-in streams", .serialized)
struct TVSignInStreamTests {
    private let chain = [
        FallbackClient(client: .visionOS, skipValidation: true),
        FallbackClient(client: .tvHtml5, skipValidation: true)
    ]

    private func resolve(
        tvBitrate: Int,
        tvDelay: TimeInterval = 0,
        chainFails: Bool = false,
        signedIn: Bool = true,
        tvToken: (@Sendable () async -> String?)? = nil,
        reported: ReportedFormats? = nil,
        cache: StreamCache = StreamCache(),
        configure: (inout StreamResolveRequest) -> Void = { _ in }
    ) async throws -> PlaybackResult {
        StubTVPlayer.reset(tvBitrate: tvBitrate, tvDelay: tvDelay, chainFails: chainFails)
        let innerTube = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [StubTVPlayer.self]
        )
        var request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: chain,
            policy: FallbackPolicy(
                useCache: false, storeInCache: false, validateStreams: false, expiredCacheFallback: false, preferAAC: false
            )
        )
        configure(&request)
        var providers = StreamResolveProviders.none
        if signedIn { providers.tvAccessToken = tvToken ?? { "tv-token" } }
        if let reported { providers.resolvedFormatHandler = { reported.add($0.itag) } }
        return try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: cache, providers: providers)
    }

    @Test("A better signed-in TV stream wins, sent with the bearer token")
    func betterStreamWins() async throws {
        let result = try await resolve(tvBitrate: 256_000)
        #expect(result.itag == 141)
        #expect(StubTVPlayer.authorizations == ["Bearer tv-token"])
    }

    @Test("An equal or worse TV stream leaves the normal one")
    func worseStreamIgnored() async throws {
        #expect(try await resolve(tvBitrate: 128_000).itag == 251)
        #expect(try await resolve(tvBitrate: 136_544).itag == 251)
    }

    @Test("The app hears once about the stream that plays, not about every candidate")
    func reportsOnce() async throws {
        let upgraded = ReportedFormats()
        #expect(try await resolve(tvBitrate: 256_000, reported: upgraded).itag == 141)
        #expect(upgraded.all == [141])

        let kept = ReportedFormats()
        #expect(try await resolve(tvBitrate: 128_000, reported: kept).itag == 251)
        #expect(kept.all == [251])
    }

    @Test("A slow TV app doesn't hold up a stream the chain already has")
    func slowTVLegTimesOut() async throws {
        let start = ContinuousClock.now
        let result = try await resolve(tvBitrate: 256_000, tvDelay: 8)
        #expect(result.itag == 251)
        #expect(ContinuousClock.now - start < .seconds(6))
    }

    @Test("The raw player call sends the TV token too")
    func rawPlayerBearer() async throws {
        StubTVPlayer.reset(tvBitrate: 256_000)
        let innerTube = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [StubTVPlayer.self]
        )
        var options = PlayerRequestOptions.default
        options.tvAccessToken = "tv-token"
        _ = try await innerTube.player(videoId: "abcdefghijk", client: .tvHtml5, options: options)
        #expect(StubTVPlayer.authorizations == ["Bearer tv-token"])
    }

    @Test("A cached TV sign-in stream isn't served once signed out")
    func cachedTVStreamNeedsSignIn() async throws {
        let cache = StreamCache()
        let caching: (inout StreamResolveRequest) -> Void = { $0.policy.useCache = true; $0.policy.storeInCache = true }
        #expect(try await resolve(tvBitrate: 256_000, cache: cache, configure: caching).itag == 141)
        #expect(await cache.isSignedInTV(videoId: "abcdefghijk"))
        #expect(try await resolve(tvBitrate: 256_000, cache: cache, configure: caching).itag == 141)
        #expect(try await resolve(tvBitrate: 256_000, signedIn: false, cache: cache, configure: caching).itag == 251)
    }

    @Test("Dropping the TV sign-in's streams keeps the others and stops late writes")
    func removeSignedInStreams() async {
        let cache = StreamCache()
        let stream = PlaybackResult(
            streamUrl: "https://stub.test/141", itag: 141, mimeType: "audio/mp4", bitrate: 1, audioQuality: "",
            videoId: "tv", title: nil, author: nil, duration: nil, expiresInSeconds: 21540, clientName: "TVHTML5",
            musicVideoType: nil, hasVideoContent: false, muxedStreamUrl: nil, loudnessDb: nil
        )
        let generation = await cache.signedInGeneration
        await cache.setSignedIn(videoId: "tv", result: stream, since: generation)
        await cache.set(videoId: "plain", result: stream)
        await cache.removeSignedInStreams()
        #expect(await cache.get(videoId: "tv") == nil)
        #expect(await cache.get(videoId: "plain") != nil)
        await cache.setSignedIn(videoId: "tv", result: stream, since: generation)
        #expect(await cache.get(videoId: "tv") == nil)
    }

    @Test("When the chain fails, a TV stream that reports no bitrate still plays")
    func tvStreamWithoutBitrate() async throws {
        #expect(try await resolve(tvBitrate: 0, chainFails: true).itag == 141)
    }

    @Test("A TV token provider that ignores cancellation doesn't hold up the chain's stream")
    func stuckTokenProvider() async throws {
        let gate = StuckGate()
        let start = ContinuousClock.now
        let result = try await resolve(tvBitrate: 256_000, tvToken: { await gate.wait() })
        #expect(result.itag == 251)
        #expect(ContinuousClock.now - start < .seconds(6))
        gate.open()
    }

    @Test("Racing a task returns its value, or nil at the limit or on cancellation, without waiting for it")
    func race() async throws {
        let quick = Task<Int?, Never> { 7 }
        #expect(await StreamFallback.value(of: quick, within: .seconds(5)) == 7)

        let gate = StuckGate()
        let stuck = Task<Int?, Never> { await gate.wait(); return 1 }
        let start = ContinuousClock.now
        #expect(await StreamFallback.value(of: stuck, within: .milliseconds(50)) == nil)
        #expect(ContinuousClock.now - start < .seconds(3))

        let waiting = Task { await StreamFallback.value(of: stuck, within: nil) }
        waiting.cancel()
        #expect(await waiting.value == nil)
        gate.open()
    }

    @Test("Signed out, downloads and low quality don't ask the TV app")
    func notAsked() async throws {
        #expect(try await resolve(tvBitrate: 256_000, signedIn: false).itag == 251)
        #expect(StubTVPlayer.authorizations.isEmpty)
        #expect(try await resolve(tvBitrate: 256_000) { $0.options.forDownload = true }.itag == 251)
        #expect(try await resolve(tvBitrate: 256_000) { $0.options.audioQuality = .low }.itag == 251)
        #expect(StubTVPlayer.authorizations.isEmpty)
    }
}
