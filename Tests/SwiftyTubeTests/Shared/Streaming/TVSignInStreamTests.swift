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
    nonisolated(unsafe) private static var bearers: [String] = []

    static func reset(tvBitrate: Int, tvDelay: TimeInterval = 0) {
        lock.withLock {
            bitrate = tvBitrate
            delay = tvDelay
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
        let (tvBitrate, tvDelay) = Self.lock.withLock { () -> (Int, TimeInterval) in
            if let bearer { Self.bearers.append(bearer) }
            return (Self.bitrate, Self.delay)
        }
        let format = bearer == nil
            ? #"{"itag":251,"url":"https://stub.test/251","mimeType":"audio/webm; codecs=\"opus\"","bitrate":136544}"#
            : #"{"itag":141,"url":"https://stub.test/141","mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":\#(tvBitrate)}"#
        let body = Data("""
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
        signedIn: Bool = true,
        reported: ReportedFormats? = nil,
        configure: (inout StreamResolveRequest) -> Void = { _ in }
    ) async throws -> PlaybackResult {
        StubTVPlayer.reset(tvBitrate: tvBitrate, tvDelay: tvDelay)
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
        if signedIn { providers.tvAccessToken = { "tv-token" } }
        if let reported { providers.resolvedFormatHandler = { reported.add($0.itag) } }
        return try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache(), providers: providers)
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

    @Test("Signed out, downloads and low quality don't ask the TV app")
    func notAsked() async throws {
        #expect(try await resolve(tvBitrate: 256_000, signedIn: false).itag == 251)
        #expect(StubTVPlayer.authorizations.isEmpty)
        #expect(try await resolve(tvBitrate: 256_000) { $0.options.forDownload = true }.itag == 251)
        #expect(try await resolve(tvBitrate: 256_000) { $0.options.audioQuality = .low }.itag == 251)
        #expect(StubTVPlayer.authorizations.isEmpty)
    }
}
