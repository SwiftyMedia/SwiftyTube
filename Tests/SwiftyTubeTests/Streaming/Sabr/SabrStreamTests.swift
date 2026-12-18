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
        // Slow enough that the first request goes out without it
        let chunks = try await collect(try stream(server, latePoToken: {
            try? await Task.sleep(for: .milliseconds(500))
            return Data([4, 5, 6])
        }))
        #expect(chunks.flatMap { [UInt8]($0.data) } == server.file.bytes)
        #expect(server.requests.first?.poToken == nil)
        #expect(server.requests.dropFirst().allSatisfy { $0.poToken == [4, 5, 6] })
    }

    @Test("A PoToken from the bootstrap goes in every request")
    func bootstrapToken() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        _ = try await collect(try stream(server, poToken: "CQk"))
        #expect(server.requests.allSatisfy { $0.poToken == [9, 9] })
    }
}
