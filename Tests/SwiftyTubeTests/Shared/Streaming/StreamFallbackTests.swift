//
//  StreamFallbackTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

private func cachedResult(videoId: String) -> PlaybackResult {
    PlaybackResult(
        streamUrl: "https://example/s",
        itag: 251,
        mimeType: "audio/webm",
        bitrate: 160000,
        audioQuality: "AUDIO_QUALITY_HIGH",
        videoId: videoId,
        title: "t",
        author: "a",
        duration: 213,
        expiresInSeconds: 3600,
        clientName: "WEB",
        musicVideoType: nil,
        hasVideoContent: false,
        muxedStreamUrl: nil,
        loudnessDb: nil
    )
}

@Suite("StreamFallback")
struct StreamFallbackTests {
    @Test("Policy and request presets")
    func presets() {
        #expect(FallbackPolicy.playback.useCache == true)
        #expect(FallbackPolicy.playback.preferAAC == false)
        #expect(FallbackPolicy.download.useCache == false)
        #expect(FallbackPolicy.download.preferAAC == true)

        let playback = StreamResolveRequest.playback(videoId: "v")
        #expect(playback.chain.count == ClientFallbackChain.preferred.count)
        #expect(playback.policy.useCache == true)

        let download = StreamResolveRequest.download(videoId: "v")
        #expect(download.options.forDownload == true)
        #expect(download.chain.count == ClientFallbackChain.forDownload.count)
        #expect(download.policy.preferAAC == true)
    }

    @Test("mpv EDL escapes URLs by length")
    func edl() {
        let edl = StreamFallback.combineVideoAndAudio(
            videoURL: "https://example/v?a=1;b=2",
            audioURL: "https://example/a",
            duration: 213
        )
        #expect(edl.hasPrefix("edl://"))
        #expect(edl.contains("https://example/v?a=1;b=2"))
        #expect(edl.contains("https://example/a"))
        #expect(edl.contains(",length=213"))
    }

    @Test("resolveFormatURL passes direct URLs, throws without cipher providers")
    func formatURL() async {
        let direct = try? JSONDecoder().decode(
            Format.self,
            from: Data(#"{"itag":18,"url":"https://example/m"}"#.utf8)
        )
        #expect(await (try? StreamFallback.resolveFormatURL(direct!)) == "https://example/m")

        let ciphered = try? JSONDecoder().decode(
            Format.self,
            from: Data(#"{"itag":22,"signatureCipher":"url=https%3A%2F%2Fexample%2F&s=abc&sp=sig"}"#.utf8)
        )
        do {
            _ = try await StreamFallback.resolveFormatURL(ciphered!)
            Issue.record("expected noStreamUrl")
        } catch let error as StreamError {
            #expect(error.errorDescription == StreamError.noStreamUrl.errorDescription)
        } catch {
            Issue.record("wrong error: \(error)")
        }
    }

    @Test("Cache hit returns without network")
    func cacheHit() async throws {
        let cache = StreamCache()
        await cache.set(videoId: "cached-v", result: cachedResult(videoId: "cached-v"))
        let client = InnerTubeClient(config: .youtube)
        let request = StreamResolveRequest(videoId: "cached-v", chain: [], policy: .playback)
        let result = try await StreamFallback.resolveFirstValid(request, using: client, cache: cache)
        #expect(result.itag == 251)
    }

    @Test("Expired-cache fallback works with empty chain")
    func expiredFallback() async throws {
        let cache = StreamCache()
        await cache.set(videoId: "expired-v", result: cachedResult(videoId: "expired-v"))
        let client = InnerTubeClient(config: .youtube)
        var policy = FallbackPolicy.playback
        policy.useCache = false
        let request = StreamResolveRequest(videoId: "expired-v", chain: [], policy: policy)
        let result = try await StreamFallback.resolveFirstValid(request, using: client, cache: cache)
        #expect(result.videoId == "expired-v")
    }

    @Test("Empty chain with no cache throws allClientsFailed")
    func emptyChain() async {
        let client = InnerTubeClient(config: .youtube)
        let request = StreamResolveRequest(
            videoId: "missing-v",
            chain: [],
            policy: FallbackPolicy(
                useCache: false,
                storeInCache: false,
                validateStreams: false,
                expiredCacheFallback: false,
                preferAAC: false
            )
        )
        do {
            _ = try await StreamFallback.resolveFirstValid(request, using: client, cache: StreamCache())
            Issue.record("expected throw")
        } catch let error as StreamError {
            #expect(error.errorDescription == StreamError.allClientsFailed.errorDescription)
        } catch {
            Issue.record("wrong error: \(error)")
        }
    }

    @Test("Tail range covers the last KiB of streams over about 1 MB")
    func tailRangeFromContentLength() {
        let base = "https://rr1---sn-x.googlevideo.com/videoplayback?itag=251&mime=audio%2Fwebm"
        #expect(StreamResolver.tailRange(of: base + "&clen=3500000") == "bytes=3498976-3499999")
        #expect(StreamResolver.tailRange(of: base + "&clen=900000") == nil)
        #expect(StreamResolver.tailRange(of: base) == nil)
        #expect(StreamResolver.tailRange(of: base + "&clen=abc") == nil)
    }

    @Test("Prepare fires once, at the caller's priority, when the chain reaches a signing client")
    func prepareWaitsForASigningClient() async throws {
        let calls = PrepareCalls()
        let providers = StreamResolveProviders(prepare: { await calls.record(Task.currentPriority) })
        try await Task(priority: .userInitiated) {
            var preparer = providers.preparer()
            preparer.start(for: .androidVr1_65_10)
            preparer.start(for: .iOS)
            try await Task.sleep(nanoseconds: 50_000_000)
            #expect(await calls.priorities.isEmpty)

            preparer.start(for: .tvHtml5SimplyEmbedded)
            preparer.start(for: .webRemix)
        }.value
        for _ in 0..<100 where await calls.priorities.isEmpty {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await calls.priorities == [.userInitiated])
    }

    @Test("Only chains with a direct client need visitor data")
    func visitorDataNeededForDirectClients() {
        #expect(ClientFallbackChain.preferred.needsVisitorData)
        #expect(![FallbackClient(client: .webRemix, skipValidation: true)].needsVisitorData)
        #expect(![FallbackClient]().needsVisitorData)
    }
}

private actor PrepareCalls {
    private(set) var priorities: [TaskPriority] = []
    func record(_ priority: TaskPriority) { priorities.append(priority) }
}
