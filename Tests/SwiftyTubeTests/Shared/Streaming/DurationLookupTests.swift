//
//  DurationLookupTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Slow `/player` answers carrying only a length; tracks how many are in
/// flight at once.
private final class StubSlowPlayer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var inFlight = 0
    nonisolated(unsafe) private static var peak = 0
    nonisolated(unsafe) private static var total = 0
    nonisolated(unsafe) static var delay: TimeInterval = 0.05

    static func reset(delay: TimeInterval) {
        lock.withLock {
            inFlight = 0
            peak = 0
            total = 0
            self.delay = delay
        }
    }

    static var stats: (peak: Int, total: Int) { lock.withLock { (peak, total) } }

    private static let body = Data(#"{"videoDetails":{"videoId":"x","lengthSeconds":"200"}}"#.utf8)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let delay = Self.lock.withLock {
            Self.inFlight += 1
            Self.total += 1
            Self.peak = max(Self.peak, Self.inFlight)
            return Self.delay
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
            Self.lock.withLock { Self.inFlight -= 1 }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Self.body)
            client.urlProtocolDidFinishLoading(self)
        }
    }
}

@Suite("Duration lookups", .serialized)
struct DurationLookupTests {
    private func makeClient() -> InnerTubeClient {
        InnerTubeClient(
            config: .music,
            auth: AuthState(visitorData: "Cgt2aXNpdG9y"),
            protocolClasses: [StubSlowPlayer.self]
        )
    }

    @Test("At most four duration lookups hit the network at once; all of them finish")
    func lookupsAreCapped() async {
        StubSlowPlayer.reset(delay: 0.05)
        let innerTube = makeClient()
        let ids = (0..<12).map { _ in "cap-\(UUID().uuidString)" }
        let durations = await withTaskGroup(of: Int?.self) { group in
            for id in ids {
                group.addTask { await innerTube.resolveDuration(videoId: id) }
            }
            var all: [Int?] = []
            for await duration in group { all.append(duration) }
            return all
        }
        #expect(durations.allSatisfy { $0 == 200 })
        #expect(StubSlowPlayer.stats.total == 12)
        #expect(StubSlowPlayer.stats.peak <= InnerTubeClient.maxDurationFetches)
    }

    @Test("A lookup cancelled while it waits for a turn makes no request")
    func cancelledLookupIsDropped() async throws {
        StubSlowPlayer.reset(delay: 0.3)
        let innerTube = makeClient()
        let busy = (0..<InnerTubeClient.maxDurationFetches).map { _ in
            let id = "busy-\(UUID().uuidString)"
            return Task { await innerTube.resolveDuration(videoId: id) }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let waitingId = "gone-\(UUID().uuidString)"
        let waiting = Task { await innerTube.resolveDuration(videoId: waitingId) }
        try await Task.sleep(nanoseconds: 20_000_000)
        waiting.cancel()

        #expect(await waiting.value == nil)
        for task in busy { _ = await task.value }
        #expect(StubSlowPlayer.stats.total == InnerTubeClient.maxDurationFetches)
        #expect(!DurationCache.isPending(waitingId))
    }

    @Test("Durations saved to disk come back on the next launch")
    func durationsPersist() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("durations-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("durations.json")
        defer {
            DurationCache.stopPersisting()
            try? FileManager.default.removeItem(at: folder)
        }
        let earlier = "disk-\(UUID().uuidString)"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"[{"id":"\#(earlier)","seconds":61}]"#.utf8).write(to: file)

        DurationCache.persist(to: file)
        #expect(DurationCache.get(earlier) == 61)

        let fresh = "disk-\(UUID().uuidString)"
        DurationCache.set(fresh, 99)
        DurationCache.save()
        let saved = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]]
        )
        let seconds = Dictionary(
            saved.compactMap { entry in
                (entry["id"] as? String).flatMap { id in (entry["seconds"] as? Int).map { (id, $0) } }
            },
            uniquingKeysWith: { $1 }
        )
        #expect(seconds[earlier] == 61)
        #expect(seconds[fresh] == 99)
    }
}
