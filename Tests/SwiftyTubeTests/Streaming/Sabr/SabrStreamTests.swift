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
        for try await chunk in stream.chunks() {
            chunks.append(chunk)
        }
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
            await server.waitForRequests(1)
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
        await server.waitForRequests(1)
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

    @Test("A PoToken from the bootstrap goes in every request")
    func bootstrapToken() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        _ = try await collect(try stream(server, poToken: "CQk"))
        #expect(server.requests.allSatisfy { $0.poToken == [9, 9] })
    }
}
