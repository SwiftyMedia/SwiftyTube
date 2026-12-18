//
//  SabrStreamTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR audio stream")
struct SabrStreamTests {
    private func stream(
        _ server: FakeSabrServer,
        from startMs: Int64 = 0,
        recorder: SleepRecorder = SleepRecorder(),
        poToken: String? = nil,
        latePoToken: (@Sendable () async -> Data?)? = nil
    ) throws -> SabrAudioStream {
        SabrAudioStream(
            bootstrap: try SabrFixture.bootstrap(file: server.file, host: server.host, poToken: poToken),
            startTimeMs: startMs,
            session: SabrStub.makeSession(),
            maxRequestsWithoutProgress: 3,
            latePoToken: latePoToken,
            sleep: recorder.sleep
        )
    }

    private func collect(_ stream: SabrAudioStream) async throws -> [SabrChunk] {
        var chunks: [SabrChunk] = []
        try await stream.run { chunks.append($0) }
        return chunks
    }

    @Test("From the start: the init segment, then every segment in order, byte for byte", arguments: ["webm", "mp4"])
    func wholeFile(container: String) async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: container))
        let chunks = try await collect(try stream(server))

        #expect(chunks.first?.isInitialization == true)
        #expect(chunks.dropFirst().map(\.sequenceNumber) == server.file.segments.map(\.sequence))
        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        for chunk in chunks.dropFirst() {
            #expect(chunk.startRange == server.file.segments[(chunk.sequenceNumber ?? 1) - 1].start)
        }

        let requests = server.requests
        #expect(requests.count == 3)
        #expect(requests.map { $0.url.query?.components(separatedBy: "&").last } == ["rn=0", "rn=1", "rn=2"])
        #expect(requests.first?.headers["Origin"] == "https://music.youtube.com")
        #expect(requests.first?.headers["Content-Type"] == "application/x-protobuf")
        #expect(requests.first?.headers["Cookie"] == nil)
        // Later requests report the format as initialized, the buffered range and the cookie from the last policy
        #expect(requests[1].initializedItags.contains(server.itag))
        #expect(requests[1].bufferedEnd == 3)
        #expect(requests[1].playerTimeMs == 15000)
        #expect(requests[1].playbackCookie == Array("cookie-1".utf8))
        #expect(requests[2].bufferedEnd == 6)
    }

    @Test("From a later time: the init segment, then the segment covering that time onwards")
    func seekStart() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let chunks = try await collect(try stream(server, from: 17000))

        #expect(chunks.first?.isInitialization == true)
        #expect(chunks.dropFirst().map(\.sequenceNumber) == [4, 5, 6, 7, 8])
        #expect(server.requests.first?.playerTimeMs == 17000)
        let tail = server.file.segments[3...].flatMap(\.data)
        #expect(chunks.dropFirst().flatMap { [UInt8]($0.data) } == tail)
    }

    @Test("A SABR redirect moves the following requests to the new googlevideo host")
    func redirect() async throws {
        let other = "rr9---sn-other\(UInt32.random(in: 1 ... 999_999)).googlevideo.com"
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.redirect(host: other)])
        server.alsoServe(other)
        defer { SabrStub.unregister(host: other) }
        let chunks = try await collect(try stream(server))

        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        let hosts = server.requests.map { $0.url.host ?? "" }
        #expect(hosts.first == server.host)
        #expect(hosts.dropFirst().allSatisfy { $0 == other })
    }

    @Test("Transient HTTP errors are retried after Retry-After, and the server's backoff is honoured")
    func retriesAndBackoff() async throws {
        let recorder = SleepRecorder()
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.status(503), .backoff(1500)])
        let chunks = try await collect(try stream(server, recorder: recorder))

        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        #expect(recorder.delays == [1000, 1500])
    }

    @Test("A non-transient HTTP error fails at once with its status")
    func httpFailure() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.status(403)])
        await #expect(throws: SabrError("SABR request failed with HTTP 403", kind: .httpStatus, httpStatus: 403)) {
            _ = try await collect(try stream(server))
        }
    }

    @Test("Responses without media stop the stream after three requests")
    func noProgressLimit() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.empty, .empty, .empty, .empty])
        let error = await #expect(throws: SabrError.self) { _ = try await collect(try stream(server)) }
        #expect(error?.message.hasPrefix("SABR made no audio progress for 3 requests") == true)
        #expect(server.requests.count == 3)
    }

    @Test("A SABR error part fails the stream")
    func sabrError() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.error])
        await #expect(throws: SabrError("SABR error sabr.malformed_config (3)")) { _ = try await collect(try stream(server)) }
    }

    @Test("Attestation required without a token fails; a late token is fetched and the request retried with it")
    func attestation() async throws {
        let refused = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.protection(status: 3)])
        let error = await #expect(throws: SabrError.self) { _ = try await collect(try stream(refused)) }
        #expect(error?.kind == .attestationRequired)

        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.protection(status: 3)])
        // Minted only once the first request has gone out, so that one carries no token
        let chunks = try await collect(try stream(server, latePoToken: {
            try? await server.waitForRequests(1)
            return Data([4, 5, 6])
        }))
        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        #expect(server.requests.count > 1)
        #expect(server.requests.first?.poToken == nil)
        #expect(server.requests.dropFirst().allSatisfy { $0.poToken == [4, 5, 6] })
    }

    @Test("Cancelling while the stream waits for a late token stops it at once, before another request")
    func lateTokenCancellation() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.protection(status: 3)])
        let audio = try stream(server, latePoToken: {
            try? await Task.sleep(for: .seconds(60))
            return Data([4, 5, 6])
        })
        let running = Task { try await audio.run { _ in } }
        try await server.waitForRequests(1)
        let cancelled = ContinuousClock.now
        running.cancel()
        await #expect(throws: CancellationError.self) { try await running.value }
        #expect(ContinuousClock.now - cancelled < .seconds(5))
        #expect(server.requests.count == 1)
    }

    @Test("A late token's wait ends on the caller's cancellation, the provider's answer or the timeout")
    func lateTokenWait() async throws {
        let slow = SabrLatePoToken(timeoutMs: 60_000) {
            try? await Task.sleep(for: .seconds(60))
            return Data([1])
        }
        defer { slow.cancel() }
        let waiting = Task { try await slow.value() }
        waiting.cancel()
        let cancelled = ContinuousClock.now
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
        #expect(ContinuousClock.now - cancelled < .seconds(5))
        #expect(!slow.isReady)

        let answered = SabrLatePoToken(timeoutMs: 60_000) { Data([7, 8]) }
        #expect(try await answered.value() == Data([7, 8]))
        #expect(answered.isReady)

        let timedOut = SabrLatePoToken(timeoutMs: 10) {
            try? await Task.sleep(for: .seconds(60))
            return Data([1])
        }
        #expect(try await timedOut.value() == nil)
    }

    @Test("Retry-After is clamped before it is scaled, so a huge value cannot overflow")
    func retryAfterBounds() {
        #expect(SabrStreamSession.retryAfterMs("1") == 1000)
        #expect(SabrStreamSession.retryAfterMs(" 3 ") == 3000)
        #expect(SabrStreamSession.retryAfterMs("0") == 250)
        #expect(SabrStreamSession.retryAfterMs("9223372036854775807") == 5000)
        #expect(SabrStreamSession.retryAfterMs("-9223372036854775808") == 250)
        #expect(SabrStreamSession.retryAfterMs("Wed, 21 Oct 2026 07:28:00 GMT") == nil)
        #expect(SabrStreamSession.retryAfterMs(nil) == nil)
    }

    @Test("A SABR error keeps its code, and its type only when that is a plain identifier")
    func errorMessages() {
        #expect(SabrStreamSession.errorMessage(type: "sabr.malformed_config", code: 3) == "SABR error sabr.malformed_config (3)")
        #expect(SabrStreamSession.errorMessage(type: "https://rr1.googlevideo.com/videoplayback?sig=x", code: 7) == "SABR error (7)")
        #expect(SabrStreamSession.errorMessage(type: "bad\nline", code: 1) == "SABR error (1)")
        #expect(SabrStreamSession.errorMessage(type: String(repeating: "a", count: 65), code: 2) == "SABR error (2)")
        #expect(SabrStreamSession.errorMessage(type: "", code: 4) == "SABR error (4)")
        #expect(SabrStreamSession.errorMessage(type: nil, code: 5) == "SABR error (5)")
    }

    @Test("Accepted protection resets the count of pending responses with an omitted allowance")
    func protectionAcceptedResets() throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let session = SabrStreamSession(try stream(server))
        func respond(_ status: Int) {
            let state = SabrStreamSession.ResponseState(requestPlayerTimeMs: 0)
            state.protectionStatus = status
            session.updateProtectionState(state)
        }
        for _ in 0 ..< 5 { respond(2) }
        #expect(session.omittedProtectionPendingCount == 5)
        respond(1)
        #expect(session.omittedProtectionPendingCount == 0)
        #expect(!session.protectionPending)
        respond(2)
        #expect(session.omittedProtectionPendingCount == 1)
    }

    @Test("A byte range past Int64 is refused, not computed")
    func byteRangeOverflow() async throws {
        #expect(SabrChunk(data: Data([1, 2, 3]), startRange: 10, isInitialization: false, sequenceNumber: 1, startMs: 0, durationMs: 1)
            .endRange == 13)
        #expect(SabrChunk(data: Data([1, 2]), startRange: .max - 1, isInitialization: false, sequenceNumber: 1, startMs: 0, durationMs: 1)
            .endRange == nil)

        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        server.mediaStartOverride = .max - 1
        await #expect(throws: SabrError("SABR segment has an invalid byte range")) { _ = try await collect(try stream(server)) }
    }

    @Test("An error from the caller's callback, even a URLError, comes back as it is with no retry", arguments: [0, 2])
    func callbackErrorIsNotRetried(failingChunk: Int) async throws {
        let recorder = SleepRecorder()
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let audio = try stream(server, recorder: recorder)
        var delivered = 0
        let error = await #expect(throws: URLError.self) {
            try await audio.run { _ in
                if delivered == failingChunk { throw URLError(.timedOut) }
                delivered += 1
            }
        }
        #expect(error?.code == .timedOut)
        #expect(delivered == failingChunk)
        #expect(server.requests.count == 1)
        #expect(recorder.delays.isEmpty)
    }

    @Test("Format metadata without its init segment does not count as initialized: the next request asks for the segment")
    func metadataAloneIsNotInitialized() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.metadataOnly])
        let chunks = try await collect(try stream(server))

        #expect(chunks.filter(\.isInitialization).count == 1)
        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        let requests = server.requests
        #expect(requests.count == 4)
        #expect(!requests[1].initializedItags.contains(server.itag))
        // Once delivered, the init segment is not asked for again
        #expect(requests.dropFirst(2).allSatisfy { $0.initializedItags.contains(server.itag) })
    }

    @Test("The format is reported initialized only once the caller has taken its init segment")
    func initializedAfterDelivery() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let session = SabrStreamSession(try stream(server))
        let format = session.selectedFormat
        let initSegment = SabrSegment(header: SabrMediaHeader(headerId: 0, formatId: format, isInitSegment: true), data: Data([1, 2, 3]))

        let metadata = SabrFormatInitialization(formatId: format, endSegmentNumber: 8)
        try await session.processEvent(.formatInitialized(metadata), .init(requestPlayerTimeMs: 0)) { _ in }
        #expect(session.initialization != nil)
        #expect(!session.initialized)

        // A callback that fails leaves the segment undelivered
        await #expect(throws: CancellationError.self) {
            try await session.processEvent(.segment(initSegment), .init(requestPlayerTimeMs: 0)) { _ in throw CancellationError() }
        }
        #expect(!session.initialized)

        try await session.processEvent(.segment(initSegment), .init(requestPlayerTimeMs: 0)) { _ in }
        #expect(session.initialized)
    }

    @Test("run waits for each chunk: no request goes out while the caller holds one, and nothing runs after it returns")
    func runIsPacedByTheCaller() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        var requestsSeen: [Int] = []
        try await stream(server).run { _ in requestsSeen.append(server.requests.count) }

        // Three segments a response: the init segment and 1-3 come from the first request, 4-6 the second, 7-8 the third
        #expect(requestsSeen == [1, 1, 1, 1, 2, 2, 2, 3, 3])
        #expect(server.requests.count == 3)
    }

    @Test("A default-active context cannot take the active set past its limit; replacing an active one still works")
    func activeContextLimit() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let session = SabrStreamSession(try stream(server))
        let state = SabrStreamSession.ResponseState(requestPlayerTimeMs: 0)
        func send(_ event: SabrEvent) async throws {
            try await session.processEvent(event, state) { _ in }
        }
        try await send(.contextSendingPolicy(start: Set(1 ... 64), stop: [], discard: []))
        await #expect(throws: SabrError("SABR active context count exceeded the memory limit")) {
            try await send(.contextUpdate(SabrContext(type: 100, value: [1], sendByDefault: true, writePolicy: 0)))
        }
        #expect(session.contexts[100] == nil)
        #expect(session.activeContextTypes.count == 64)

        // An active type can still be stored, a later policy still passes, and a new type not sent by default is only stored
        try await send(.contextUpdate(SabrContext(type: 5, value: [2], sendByDefault: true, writePolicy: 0)))
        #expect(session.contexts[5]?.value == [2])
        try await send(.contextSendingPolicy(start: [], stop: [], discard: []))
        try await send(.contextUpdate(SabrContext(type: 101, value: [3], sendByDefault: false, writePolicy: 0)))
        #expect(session.contexts[101] != nil)
        #expect(!session.activeContextTypes.contains(101))
    }

    @Test("A media segment whose bytes overlap the ones before it is refused before it is delivered")
    func overlappingByteRanges() async throws {
        let file = SabrTestFile(container: "webm")
        // Inside the init segment, then every segment at the first one's offset
        for (start, delivered) in [(Int64(1), 1), (file.segments[0].start, 2)] {
            let server = FakeSabrServer(file: file)
            server.mediaStartOverride = start
            let audio = try stream(server)
            var chunks: [SabrChunk] = []
            let error = await #expect(throws: SabrError.self) { try await audio.run { chunks.append($0) } }
            #expect(error?.message.hasSuffix("overlaps the bytes before it") == true, "\(start)")
            #expect(chunks.count == delivered, "\(start)")
        }
    }

    @Test("The fake server's request wait returns at once when met, and otherwise ends with its timeout or cancellation")
    func boundedRequestWait() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        try await server.waitForRequests(0)
        await #expect(throws: FakeSabrServer.WaitTimedOut.self) { try await server.waitForRequests(1, timeout: .milliseconds(20)) }

        let waiting = Task { try await server.waitForRequests(1, timeout: .seconds(60)) }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }

        // Waiters that gave up are gone, so a request resumes only the one still waiting
        let met = Task { try await server.waitForRequests(1) }
        _ = try await collect(try stream(server))
        try await met.value
        try await server.waitForRequests(3)
    }

    @Test("A PoToken from the bootstrap goes in every request")
    func bootstrapToken() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        _ = try await collect(try stream(server, poToken: "CQk"))
        #expect(server.requests.allSatisfy { $0.poToken == [9, 9] })
    }
}
