//
//  SabrChainTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers InnerTube `/player` per client (and for the TV sign-in) as the test sets up
private final class ChainPlayerStub: URLProtocol, @unchecked Sendable {
    enum Answer {
        /// Formats with neither URL nor cipher, and a SABR URL on `host`
        case sabr(host: String, file: SabrTestFile)
        case direct(itag: Int, mime: String, bitrate: Int)
        case garbage
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var signedIn: Answer?

    static func reset(_ answers: [String: Answer], signedIn: Answer? = nil) {
        lock.withLock {
            self.answers = answers
            self.signedIn = signedIn
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let bearer = request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true
        let name = Self.clientName(in: request)
        let answer = Self.lock.withLock { bearer ? Self.signedIn : Self.answers[name] } ?? .garbage
        let body: Data
        switch answer {
        case .sabr(let host, let file):
            body = (try? JSONSerialization.data(withJSONObject: SabrFixture.playerResponse(host: host, file: file))) ?? Data()
        case .direct(let itag, let mime, let bitrate):
            body = Data("""
            {"playabilityStatus":{"status":"OK"},"streamingData":{"expiresInSeconds":"21540","adaptiveFormats":[
             {"itag":\(itag),"url":"https://stub.test/\(itag)","mimeType":"\(mime)","bitrate":\(bitrate)}]},
             "videoDetails":{"videoId":"dQw4w9WgXcQ","title":"t","author":"a","lengthSeconds":"40"}}
            """.utf8)
        case .garbage:
            body = Data("not json".utf8)
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }

    private static func clientName(in request: URLRequest) -> String {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return InnerTubeDecode.string(at: ["context", "client", "clientName"], in: json ?? [:]) ?? "?"
    }
}

@Suite("SABR in the fallback chain", .serialized)
struct SabrChainTests {
    private static let opus = "audio/webm; codecs=\\\"opus\\\""
    private static let aac = "audio/mp4; codecs=\\\"mp4a.40.2\\\""

    private func resolve(
        chain: [YouTubeClient],
        proxy: SabrProxy,
        cache: StreamCache = StreamCache(),
        signedIn: Bool = false
    ) async throws -> PlaybackResult {
        let innerTube = InnerTubeClient(
            config: .music, auth: AuthState(visitorData: "Cgt2aXNpdG9y"), protocolClasses: [ChainPlayerStub.self]
        )
        let request = StreamResolveRequest(
            videoId: "dQw4w9WgXcQ",
            chain: chain.map { FallbackClient(client: $0, skipValidation: true) },
            policy: FallbackPolicy(useCache: true, storeInCache: true, validateStreams: false, expiredCacheFallback: false, preferAAC: false)
        )
        var providers = StreamResolveProviders.none
        // The fixture's SABR URL carries an `n`, which this leaves as it is
        providers.cipherURL = { text, _ in
            URLComponents(string: "?" + text)?.queryItems?.first { $0.name == "url" }?.value ?? ""
        }
        providers.playerJs = { "" }
        providers.sabrProxy = proxy
        if signedIn { providers.tvAccessToken = { "tv-token" } }
        return try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: cache, providers: providers)
    }

    @Test("A SABR-only answer waits for the clients after it, so a direct URL still wins")
    func directURLBeatsSabr() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let proxy = SabrProxy(session: SabrStub.makeSession(), settings: SabrProxy.Settings())
        defer { Task { await proxy.stop() } }
        ChainPlayerStub.reset([
            "WEB_REMIX": .sabr(host: server.host, file: server.file),
            "IOS": .direct(itag: 140, mime: Self.aac, bitrate: 130_000)
        ])
        let result = try await resolve(chain: [.webRemix, .iOS], proxy: proxy)
        #expect(result.streamUrl == "https://stub.test/140")
        #expect(server.requests.isEmpty)
        #expect(await proxy.tracks.isEmpty)
    }

    @Test("With no direct URL anywhere SABR plays from the proxy, and a stopped track isn't served from the cache")
    func sabrWhenNothingElse() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let proxy = SabrProxy(session: SabrStub.makeSession(), settings: SabrProxy.Settings())
        defer { Task { await proxy.stop() } }
        ChainPlayerStub.reset(["WEB_REMIX": .sabr(host: server.host, file: server.file), "IOS": .garbage])
        let cache = StreamCache()
        let first = try await resolve(chain: [.webRemix, .iOS], proxy: proxy, cache: cache)
        let url = try #require(URL(string: first.streamUrl))
        #expect(url.host == "127.0.0.1")
        #expect(await proxy.isServing(url))
        #expect(await cache.get(videoId: "dQw4w9WgXcQ")?.streamUrl == first.streamUrl)
        #expect(try await resolve(chain: [.webRemix, .iOS], proxy: proxy, cache: cache).streamUrl == first.streamUrl)

        await proxy.stop(url)
        let again = try await resolve(chain: [.webRemix, .iOS], proxy: proxy, cache: cache)
        #expect(again.streamUrl != first.streamUrl)
        #expect(await proxy.isServing(try #require(URL(string: again.streamUrl))))
    }

    @Test("A TV stream that beats a SABR stream stops the SABR track nobody will play")
    func tvUpgradeStopsSabr() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let proxy = SabrProxy(session: SabrStub.makeSession(), settings: SabrProxy.Settings())
        defer { Task { await proxy.stop() } }
        ChainPlayerStub.reset(
            ["WEB_REMIX": .sabr(host: server.host, file: server.file), "TVHTML5": .garbage],
            signedIn: .direct(itag: 141, mime: Self.aac, bitrate: 256_000)
        )
        let result = try await resolve(chain: [.webRemix, .tvHtml5], proxy: proxy, signedIn: true)
        #expect(result.itag == 141)
        #expect(!server.requests.isEmpty)
        #expect(await proxy.tracks.isEmpty)
    }
}
