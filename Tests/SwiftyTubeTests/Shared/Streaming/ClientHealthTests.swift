//
//  ClientHealthTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers `/player` per client (read from the request body) and records
/// which clients were asked, in order.
private final class StubClients: URLProtocol, @unchecked Sendable {
    enum Answer {
        case rateLimited, retired, playable, hls, garbage, botCheck, refused
    }

    /// The visitor data `guide` hands out, unlike the one the tests start with
    static let newVisitor = "Cgduvisitor"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var newGuestAnswers: [Answer] = []
    nonisolated(unsafe) private static var askedClients: [String] = []

    /// `newGuests` answers the `/player` requests of new guests in turn; they get `answers` once it runs out
    static func reset(_ answers: [String: Answer], newGuests: [Answer] = []) {
        lock.withLock {
            self.answers = answers
            newGuestAnswers = newGuests
            askedClients = []
        }
    }

    static var asked: [String] { lock.withLock { askedClients } }

    private static let playable = Data("""
    {"playabilityStatus":{"status":"OK"},
     "streamingData":{"expiresInSeconds":"21540","adaptiveFormats":[{"itag":251,
       "url":"https://stub.googlevideo.test/videoplayback?itag=251&clen=900000",
       "mimeType":"audio/webm; codecs=\\"opus\\"","bitrate":136544,
       "audioQuality":"AUDIO_QUALITY_MEDIUM","audioChannels":2}]},
     "videoDetails":{"videoId":"abcdefghijk","title":"t","author":"a","lengthSeconds":"200"}}
    """.utf8)
    // Curly apostrophe, as YouTube sends it.
    private static let rateLimited = Data("""
    {"playabilityStatus":{"status":"UNPLAYABLE","reason":"This content isn\u{2019}t available, try again later."}}
    """.utf8)
    private static let hls = Data("""
    {"playabilityStatus":{"status":"OK"},
     "streamingData":{"expiresInSeconds":"21540","hlsManifestUrl":"https://stub.googlevideo.test/manifest.m3u8"},
     "videoDetails":{"videoId":"abcdefghijk","title":"t","author":"a","lengthSeconds":"200"}}
    """.utf8)
    private static let retired = Data("""
    {"playabilityStatus":{"status":"ERROR","reason":"YouTube is no longer supported in this application or device."}}
    """.utf8)

    private static let botCheck = Data("""
    {"playabilityStatus":{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm you\u{2019}re not a bot"}}
    """.utf8)
    private static let refused = Data("""
    {"error":{"code":400,"message":"Precondition check failed.","status":"FAILED_PRECONDITION"}}
    """.utf8)
    private static let guide = Data("""
    {"responseContext":{"visitorData":"\(newVisitor)"}}
    """.utf8)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let isGuide = url.lastPathComponent == "guide"
        let isNewGuest = request.value(forHTTPHeaderField: "X-Goog-Visitor-Id") == Self.newVisitor
        let name = isGuide ? "guide" : Self.clientName(in: request) ?? "?"
        let answer: Answer? = Self.lock.withLock {
            Self.askedClients.append(name)
            if isNewGuest, !Self.newGuestAnswers.isEmpty { return Self.newGuestAnswers.removeFirst() }
            return Self.answers[name]
        }
        let body: Data
        switch answer {
        case .rateLimited: body = Self.rateLimited
        case .retired: body = Self.retired
        case .hls: body = Self.hls
        case .garbage: body = Data("not json".utf8)
        case .botCheck: body = Self.botCheck
        case .refused: body = Self.refused
        case .playable, nil: body = isGuide ? Self.guide : Self.playable
        }
        let response = HTTPURLResponse(
            url: url, statusCode: answer == .refused ? 400 : 200, httpVersion: nil, headerFields: nil
        )!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }

    private static func clientName(in request: URLRequest) -> String? {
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
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let context = json?["context"] as? [String: Any]
        return (context?["client"] as? [String: Any])?["clientName"] as? String
    }
}

/// Answers the Range check for `stub.googlevideo.test` only (registered
/// globally, since the check goes through `URLSession.shared`).
private final class StubRange: URLProtocol, @unchecked Sendable {
    static let host = "stub.googlevideo.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var checks = 0
    nonisolated(unsafe) private static var status = 206
    nonisolated(unsafe) private static var servesOnlyStart = false

    static func reset(status: Int, servesOnlyStart: Bool = false) {
        lock.withLock {
            checks = 0
            self.status = status
            self.servesOnlyStart = servesOnlyStart
        }
    }

    static var count: Int { lock.withLock { checks } }

    override static func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let status = Self.lock.withLock {
            Self.checks += 1
            let isStart = request.value(forHTTPHeaderField: "Range")?.hasPrefix("bytes=0-1023") == true
            return Self.servesOnlyStart && !isStart ? 403 : Self.status
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(count: status == 206 ? 1024 : 0))
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Client health", .serialized)
struct ClientHealthTests {
    private static let policy = FallbackPolicy(
        useCache: false,
        storeInCache: false,
        validateStreams: false,
        expiredCacheFallback: false,
        preferAAC: false
    )

    private func makeClient() -> InnerTubeClient {
        // Visitor data set, so no priming request.
        InnerTubeClient(
            config: .music,
            auth: AuthState(visitorData: "Cgt2aXNpdG9y"),
            protocolClasses: [StubClients.self]
        )
    }

    @Test("Reasons are read as rate limit, retired client, or other")
    func classifiesReasons() {
        #expect(UnplayableKind(reason: "This content isn't available, try again later.") == .rateLimited)
        #expect(UnplayableKind(reason: "This content isn\u{2019}t available, try again later.") == .rateLimited)
        #expect(UnplayableKind(reason: "YouTube is no longer supported in this application or device.") == .clientRetired)
        #expect(UnplayableKind(reason: "Sign in to confirm you\u{2019}re not a bot") == .botCheck)
        #expect(UnplayableKind(reason: "Sign in to confirm your age") == .other)
        #expect(UnplayableKind(reason: "Video unavailable") == .other)
        #expect(UnplayableKind(error: StreamError.noStreams) == .other)
    }

    @Test("A rate-limit answer skips the other direct clients; the web client is still asked")
    func rateLimitSkipsDirectClients() async throws {
        StubClients.reset(["VISIONOS": .rateLimited])
        let request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [
                FallbackClient(client: .visionOS, skipValidation: false),
                FallbackClient(client: .androidVr1_65_10, skipValidation: false),
                FallbackClient(client: .iOS, skipValidation: true),
                FallbackClient(client: .webRemix, skipValidation: true)
            ],
            policy: Self.policy
        )
        let result = try await StreamFallback.resolveFirstValid(request, using: makeClient(), cache: StreamCache())
        #expect(StubClients.asked == ["VISIONOS", "WEB_REMIX"])
        #expect(result.clientName == "WEB_REMIX")
    }

    @Test("The rate limit lasts one resolve: the next song asks the direct clients again")
    func rateLimitIsPerResolve() async throws {
        StubClients.reset(["VISIONOS": .rateLimited])
        let innerTube = makeClient()
        let chain = [
            FallbackClient(client: .visionOS, skipValidation: false),
            FallbackClient(client: .iOS, skipValidation: true),
            FallbackClient(client: .webRemix, skipValidation: true)
        ]
        let request = StreamResolveRequest(videoId: "abcdefghijk", chain: chain, policy: Self.policy)
        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        StubClients.reset([:])
        let next = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        #expect(StubClients.asked == ["VISIONOS"])
        #expect(next.clientName == "VISIONOS")
    }

    @Test("A retired client is not asked again by the same InnerTubeClient")
    func retiredClientIsSkipped() async throws {
        StubClients.reset(["TVHTML5_SIMPLY_EMBEDDED_PLAYER": .retired])
        let innerTube = makeClient()
        let request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [
                FallbackClient(client: .tvHtml5SimplyEmbedded, skipValidation: false),
                FallbackClient(client: .iOS, skipValidation: true)
            ],
            policy: Self.policy
        )
        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        #expect(StubClients.asked == ["TVHTML5_SIMPLY_EMBEDDED_PLAYER", "IOS", "IOS"])
    }

    private static func checkedRequest(trust: Bool) -> StreamResolveRequest {
        StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [FallbackClient(client: .androidVr1_65_10, skipValidation: false)],
            policy: FallbackPolicy(
                useCache: false,
                storeInCache: false,
                validateStreams: true,
                expiredCacheFallback: false,
                preferAAC: false,
                trustRecentlyValidatedClients: trust
            )
        )
    }

    @Test("A client whose URL passed the Range check is trusted; a reported failure ends that")
    func trustSkipsRangeCheck() async throws {
        URLProtocol.registerClass(StubRange.self)
        defer { URLProtocol.unregisterClass(StubRange.self) }
        StubClients.reset([:])
        StubRange.reset(status: 206)
        let innerTube = makeClient()
        let request = Self.checkedRequest(trust: true)

        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        #expect(StubRange.count == 1)

        await StreamFallback.streamFailed(videoId: "abcdefghijk", using: innerTube, cache: StreamCache())
        _ = try await StreamFallback.resolveFirstValid(request, using: innerTube, cache: StreamCache())
        #expect(StubRange.count == 2)
    }

    @Test("Without the opt-in, or after a failed check, every URL is checked")
    func trustNeedsOptInAndAPass() async throws {
        URLProtocol.registerClass(StubRange.self)
        defer { URLProtocol.unregisterClass(StubRange.self) }
        StubClients.reset([:])
        StubRange.reset(status: 206)
        let innerTube = makeClient()
        let plain = Self.checkedRequest(trust: false)
        _ = try await StreamFallback.resolveFirstValid(plain, using: innerTube, cache: StreamCache())
        _ = try await StreamFallback.resolveFirstValid(plain, using: innerTube, cache: StreamCache())
        #expect(StubRange.count == 2)

        let other = makeClient()
        StubRange.reset(status: 403)
        let trusting = Self.checkedRequest(trust: true)
        _ = try? await StreamFallback.resolveFirstValid(trusting, using: other, cache: StreamCache())
        StubRange.reset(status: 206)
        _ = try await StreamFallback.resolveFirstValid(trusting, using: other, cache: StreamCache())
        #expect(StubRange.count == 1)
    }

    @Test("An HLS answer counts as the client working, so failures either side of it aren't in a row")
    func hlsClearsFailures() async throws {
        let innerTube = makeClient()
        let request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [FallbackClient(client: .visionOS, skipValidation: true)],
            policy: Self.policy
        )
        StubClients.reset(["VISIONOS": .garbage])
        _ = try? await StreamFallback.resolveVideoStream(request, using: innerTube)
        StubClients.reset(["VISIONOS": .hls])
        let stream = try await StreamFallback.resolveVideoStream(request, using: innerTube)
        guard case .hls(let manifest) = stream.stream else {
            Issue.record("Expected HLS, got \(stream.stream)")
            return
        }
        #expect(manifest == "https://stub.googlevideo.test/manifest.m3u8")
        StubClients.reset(["VISIONOS": .garbage])
        _ = try? await StreamFallback.resolveVideoStream(request, using: innerTube)
        let failing = await innerTube.failingClients
        #expect(!failing.isCoolingDown(.visionOS))
    }

    @Test("A URL that serves only the start of the stream fails the Range check")
    func partialStreamIsRejected() async throws {
        URLProtocol.registerClass(StubRange.self)
        defer { URLProtocol.unregisterClass(StubRange.self) }
        StubClients.reset([:])
        StubRange.reset(status: 206, servesOnlyStart: true)
        await #expect(throws: StreamError.self) {
            try await StreamFallback.resolveFirstValid(Self.checkedRequest(trust: false), using: makeClient(), cache: StreamCache())
        }
        #expect(StubRange.count == 1)
    }

    private static func visionOSRequest() -> StreamResolveRequest {
        StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [
                FallbackClient(client: .visionOS, skipValidation: false),
                FallbackClient(client: .webRemix, skipValidation: true)
            ],
            policy: policy
        )
    }

    @Test("A refused guest is replaced, and the new one is kept for the next song", arguments: [true, false])
    func refusedGuestIsReplaced(byBotCheck: Bool) async throws {
        let innerTube = makeClient()
        let refusal: StubClients.Answer = byBotCheck ? .botCheck : .refused
        StubClients.reset(["VISIONOS": refusal], newGuests: [.playable, .playable])
        let first = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
        #expect(first.clientName == "VISIONOS")
        #expect(StubClients.asked == ["VISIONOS", "guide", "VISIONOS"])

        let next = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
        #expect(next.clientName == "VISIONOS")
        #expect(StubClients.asked == ["VISIONOS", "guide", "VISIONOS", "VISIONOS"])
    }

    @Test("A new guest that is refused too makes way for another")
    func refusedNewGuestIsReplaced() async throws {
        StubClients.reset(["VISIONOS": .refused], newGuests: [.botCheck, .refused, .playable])
        let result = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: makeClient(), cache: StreamCache())
        #expect(result.clientName == "VISIONOS")
        #expect(StubClients.asked == ["VISIONOS", "guide", "VISIONOS", "guide", "VISIONOS", "guide", "VISIONOS"])
    }

    @Test("When new guests are refused too, the chain goes on and the next song doesn't try them again")
    func newGuestsAreLimited() async throws {
        let innerTube = makeClient()
        StubClients.reset(["VISIONOS": .refused])
        let first = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
        #expect(first.clientName == "WEB_REMIX")
        #expect(StubClients.asked.filter { $0 == "guide" }.count == 3)

        StubClients.reset(["VISIONOS": .refused])
        _ = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
        #expect(StubClients.asked == ["VISIONOS", "WEB_REMIX"])
    }

    private func makeSignedInClient() -> InnerTubeClient {
        InnerTubeClient(
            config: .music,
            auth: AuthState(cookies: ["SAPISID": "test"], sapisid: "test", visitorData: "Cgt2aXNpdG9y"),
            protocolClasses: [StubClients.self]
        )
    }

    @Test("A refused signed-in session asks as a new guest and stays signed in")
    func refusedSignedInSessionAsksAsGuest() async throws {
        let innerTube = makeSignedInClient()
        StubClients.reset(["VISIONOS": .refused], newGuests: [.refused, .playable, .playable])
        for _ in 0..<2 {
            let result = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
            #expect(result.clientName == "VISIONOS")
        }
        #expect(StubClients.asked == ["VISIONOS", "guide", "VISIONOS", "guide", "VISIONOS", "VISIONOS"])
        let auth = await innerTube.currentAuth()
        #expect(auth.sapisid == "test")
        #expect(auth.visitorData == "Cgt2aXNpdG9y")
        let guestAuth = await innerTube.guestCompanion?.currentAuth()
        #expect(guestAuth?.sapisid == nil)
        #expect(guestAuth?.cookies.isEmpty == true)
    }

    @Test("Signed in, a bot check goes on to the web client")
    func signedInBotCheckKeepsTheSession() async throws {
        let innerTube = makeSignedInClient()
        StubClients.reset(["VISIONOS": .botCheck])
        let result = try await StreamFallback.resolveFirstValid(Self.visionOSRequest(), using: innerTube, cache: StreamCache())
        #expect(result.clientName == "WEB_REMIX")
        #expect(StubClients.asked == ["VISIONOS", "WEB_REMIX"])
    }

    @Test("Video resolution skips the other direct clients after a rate-limit answer too")
    func videoRateLimitSkipsDirectClients() async throws {
        StubClients.reset(["VISIONOS": .rateLimited])
        let request = StreamResolveRequest(
            videoId: "abcdefghijk",
            chain: [
                FallbackClient(client: .visionOS, skipValidation: false),
                FallbackClient(client: .iOS, skipValidation: true),
                FallbackClient(client: .web, skipValidation: true)
            ],
            policy: Self.policy
        )
        // The stub only offers audio, so the video resolve itself fails;
        // this checks which clients were asked.
        _ = try? await StreamFallback.resolveVideoStream(request, using: makeClient())
        #expect(StubClients.asked == ["VISIONOS", "WEB"])
    }
}
