//
//  JSCipherLiveTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 06/12/2026.
//

// Live end to end: real player.js compiled by SwiftyJS, ciphered
// formats from InnerTube, and googlevideo must actually serve the bytes.
// Network-bound, so opt in: SWIFTYTUBE_LIVE_CIPHER=1 swift test

import Foundation
import SwiftyJS
import Testing

@testable import SwiftyTube

private enum StreamURLHasN {
    static func check(_ url: String) -> Bool {
        URLComponents(string: url)?.queryItems?.contains { $0.name == "n" } == true
    }
}

private enum LiveCipher {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["SWIFTYTUBE_LIVE_CIPHER"] == "1"
    }
}

@Suite("SwiftyJS cipher live", .enabled(if: LiveCipher.isEnabled), .serialized)
struct JSCipherLiveTests {
    @Test("SwiftyJS-signed URLs are served by googlevideo")
    func signedURLsPlay() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("swiftyjs-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fetcher = PlayerJsFetcher(cacheDirectory: dir)
        let engine = JSCipherEngine(fetcher: fetcher, store: PlayerProgramStore())
        let innerTube = InnerTubeClient(config: .youtube)

        let clock = ContinuousClock()
        let compileStart = clock.now
        let program = try await engine.program()
        print("SwiftyJS live: player \(program.playerHash ?? "?") compiled in \(clock.now - compileStart), report \(program.report)")
        let sts = try await fetcher.getSignatureTimestamp()

        var signed = 0
        var rewritten = 0
        for client in [YouTubeClient.tvHtml5, .tvHtml5SimplyEmbedded, .webRemix, .web, .mobile, .visionOS, .iOS, .androidVr1_65_10] {
            let response: PlayerResponse
            do {
                response = try await innerTube.playerResponse(
                    videoId: "dQw4w9WgXcQ",
                    client: client,
                    options: PlayerRequestOptions(signatureTimestamp: sts)
                )
            } catch {
                print("SwiftyJS live: \(client.clientName) request failed: \(error)")
                continue
            }
            let formats = (response.streamingData?.adaptiveFormats ?? []) + (response.streamingData?.formats ?? [])
            let audio = formats.filter { $0.mimeType?.hasPrefix("audio/") == true }
            print("SwiftyJS live: \(client.clientName) formats=\(formats.count) url=\(formats.filter { $0.url != nil }.count) " +
                "cipher=\(formats.filter { ($0.signatureCipher ?? $0.cipher) != nil }.count) " +
                "withN=\(formats.filter { $0.url.map(StreamURLHasN.check) == true }.count) status=\(response.playabilityStatus?.status ?? "?")")

            if let format = audio.first(where: { ($0.signatureCipher ?? $0.cipher) != nil }),
               let cipher = format.signatureCipher ?? format.cipher {
                let start = clock.now
                let url = try await engine.resolveCipherURL(cipherText: cipher)
                let elapsed = clock.now - start
                let valid = await StreamResolver.validateStream(url: url, range: "bytes=0-1023")
                print("SwiftyJS live: \(client.clientName) itag \(format.itag ?? 0) ciphered, signed in \(elapsed), served=\(valid)")
                if valid { signed += 1 }
            } else if let format = audio.first(where: { $0.url.map { StreamURLHasN.check($0) } == true }), let raw = format.url {
                let url = try await program.rewritingN(in: raw, onNFailure: .fail)
                let valid = await StreamResolver.validateStream(url: url, range: "bytes=0-1023")
                print("SwiftyJS live: \(client.clientName) itag \(format.itag ?? 0) direct with n, rewritten served=\(valid)")
                if valid { rewritten += 1 }
            } else {
                print("SwiftyJS live: \(client.clientName) status \(response.playabilityStatus?.status ?? "?"), " +
                    "no ciphered or n-bearing audio")
            }
        }
        #expect(signed + rewritten >= 1, "no client produced a ciphered stream that played")
    }

    /// Trop's call, narrowed to the YouTube Music web client so the cipher
    /// actually runs: `.live` providers, the shared SwiftyJS engine, no WebView.
    @Test("Music playback through WEB_REMIX resolves and plays with .live providers")
    func webRemixPlaybackWithLiveProviders() async throws {
        var policy = FallbackPolicy.playback
        policy.useCache = false
        policy.storeInCache = false
        // Signing only: a guest WEB_REMIX URL is otherwise tail-checked and
        // rejected (see SignedOutPlaybackLiveTests).
        policy.validateStreams = false
        let clock = ContinuousClock()
        for videoId in ["dQw4w9WgXcQ", "kJQP7kiw5Fk", "fJ9rUzIMcZQ"] {
            let request = StreamResolveRequest(
                videoId: videoId,
                chain: [FallbackClient(client: .webRemix, skipValidation: true)],
                policy: policy
            )
            let start = clock.now
            let result = try await StreamFallback.resolveFirstValid(
                request,
                using: InnerTubeClient(config: .music),
                cache: StreamCache(),
                providers: .live
            )
            let elapsed = clock.now - start
            // The start is served whenever the signature is right
            let served = await StreamResolver.validateStream(url: result.streamUrl, range: "bytes=0-1023")
            print("SwiftyJS live: WEB_REMIX \(videoId) itag \(result.itag) resolved in \(elapsed), served=\(served)")
            #expect(result.clientName == YouTubeClient.webRemix.clientName)
            #expect(served, "googlevideo rejected the SwiftyJS-signed URL for \(videoId)")
        }
    }
}

/// Signed-out playback. A guest client that has not browsed has no visitor
/// data, VISIONOS then returns no streams (its replies never carry visitor
/// data either), and every song fell through to WEB_REMIX. Signed out,
/// googlevideo stops serving those URLs after about 1 MB because it does
/// not accept SwiftyTube's GVS PoToken, so mpv's first request got 403.
@Suite("Signed-out playback live", .enabled(if: LiveCipher.isEnabled), .serialized)
struct SignedOutPlaybackLiveTests {
    static var policy: FallbackPolicy {
        var policy = FallbackPolicy.playback
        policy.useCache = false
        policy.storeInCache = false
        return policy
    }

    /// mpv's first request: an open-ended range, headers only.
    static func openStatus(_ url: String) async -> Int {
        guard let url = URL(string: url) else { return -1 }
        var request = URLRequest(url: url)
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return -1 }
        bytes.task.cancel()
        return (response as? HTTPURLResponse)?.statusCode ?? -1
    }

    @Test("An unprimed guest client plays through a direct client")
    func unprimedGuestUsesDirectClient() async throws {
        let tube = InnerTubeClient(config: .music)
        #expect(await tube.auth.visitorData == nil)
        let clock = ContinuousClock()
        for videoId in ["kJQP7kiw5Fk", "fJ9rUzIMcZQ", "JGwWNGJdvx8"] {
            let start = clock.now
            let result = try await StreamFallback.resolveFirstValid(
                StreamResolveRequest(videoId: videoId, policy: Self.policy),
                using: tube,
                cache: StreamCache(),
                providers: .live
            )
            let elapsed = clock.now - start
            let status = await Self.openStatus(result.streamUrl)
            print("Signed-out live: \(videoId) via \(result.clientName) in \(elapsed), open=\(status)")
            #expect(result.clientName != YouTubeClient.webRemix.clientName)
            #expect((200 ... 299).contains(status), "mpv's open of \(videoId) would fail with \(status)")
        }
        #expect(await tube.auth.visitorData != nil)
    }

    @Test("Signed-out WEB_REMIX never returns a URL mpv cannot open")
    func guestWebRemixIsTailChecked() async throws {
        let tube = InnerTubeClient(config: .music)
        for videoId in ["dQw4w9WgXcQ", "kJQP7kiw5Fk", "fJ9rUzIMcZQ"] {
            let request = StreamResolveRequest(
                videoId: videoId,
                chain: [FallbackClient(client: .webRemix, skipValidation: true)],
                policy: Self.policy
            )
            do {
                let result = try await StreamFallback.resolveFirstValid(
                    request, using: tube, cache: StreamCache(), providers: .live
                )
                let status = await Self.openStatus(result.streamUrl)
                print("Signed-out live: WEB_REMIX \(videoId) returned, open=\(status)")
                #expect((200 ... 299).contains(status), "returned a URL that 403s on open: \(videoId)")
            } catch let error as StreamError {
                guard case .validationFailed = error else { throw error }
                print("Signed-out live: WEB_REMIX \(videoId) rejected by the tail check")
            }
        }
    }
}
