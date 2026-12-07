//
//  PlayerJsFetcherTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Serves iframe_api and base.js from memory and counts the requests.
private final class StubYouTube: URLProtocol, @unchecked Sendable {
    struct State {
        var hash = "feedf00d"
        var playerStatus = 200
        var hashDelay: UInt32 = 0
        var hashRequests = 0
        var downloads = 0
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = State()

    static func reset(_ configure: (inout State) -> Void = { _ in }) {
        lock.withLock {
            state = State()
            configure(&state)
        }
    }

    static var current: State { lock.withLock { state } }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubYouTube.self]
        return URLSession(configuration: configuration)
    }

    static func playerSource(_ hash: String) -> String {
        "var _yt_player={};(function(g){var cfg={signatureTimestamp:20788,id:'\(hash)'};})(_yt_player);"
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let path = url.path
        var status = 200
        var body = Data()
        let snapshot: State = Self.lock.withLock {
            if path == "/iframe_api" { Self.state.hashRequests += 1 }
            if path.hasSuffix("/base.js") { Self.state.downloads += 1 }
            return Self.state
        }
        if path == "/iframe_api" {
            if snapshot.hashDelay > 0 { usleep(snapshot.hashDelay) }
            body = Data(#"var u='https:\/\/www.youtube.com\/s\/player\/\#(snapshot.hash)\/www-widgetapi.vflset\/www-widgetapi.js';"#.utf8)
        } else if path.hasSuffix("/base.js") {
            status = snapshot.playerStatus
            body = Data((status == 200 ? Self.playerSource(snapshot.hash) : "<html>error</html>").utf8)
        } else {
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: body)
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("PlayerJsFetcher", .serialized)
struct PlayerJsFetcherTests {
    /// A cache directory holding `hash`'s player, checked `age` seconds ago.
    private func cache(hash: String = "feedf00d", age: TimeInterval) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("player-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try StubYouTube.playerSource(hash).write(to: dir.appendingPathComponent("player_\(hash).js"), atomically: true, encoding: .utf8)
        try "\(hash)\n\(Date().timeIntervalSince1970 - age)".write(
            to: dir.appendingPathComponent("current_hash.txt"), atomically: true, encoding: .utf8
        )
        return dir
    }

    private func fetcher(_ dir: URL) -> PlayerJsFetcher {
        PlayerJsFetcher(
            cacheDirectory: dir,
            session: StubYouTube.session(),
            configStore: PlayerConfigStore(remoteURL: URL(string: "http://127.0.0.1:9/player_configs.json")!)
        )
    }

    @Test("An expired check keeps the cached player when the hash is unchanged")
    func unchangedHashSkipsTheDownload() async throws {
        StubYouTube.reset()
        let dir = try cache(age: 7 * 3600)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fetcher = fetcher(dir)

        let player = try await fetcher.getPlayer()
        #expect(player.hash == "feedf00d")
        #expect(player.js == StubYouTube.playerSource("feedf00d"))
        #expect(StubYouTube.current.hashRequests == 1)
        #expect(StubYouTube.current.downloads == 0)

        // The check counts as fresh again.
        #expect(await fetcher.cachedPlayer()?.hash == "feedf00d")
        _ = try await fetcher.getPlayer()
        #expect(StubYouTube.current.hashRequests == 1)
    }

    @Test("A new hash downloads the new player and drops the old one")
    func newHashDownloads() async throws {
        StubYouTube.reset { $0.hash = "beefcafe" }
        let dir = try cache(age: 7 * 3600)
        defer { try? FileManager.default.removeItem(at: dir) }

        let player = try await fetcher(dir).getPlayer()
        #expect(player.hash == "beefcafe")
        #expect(StubYouTube.current.downloads == 1)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("player_feedf00d.js").path))
    }

    @Test("Concurrent callers share one hash check")
    func concurrentCallersShareOneCheck() async throws {
        StubYouTube.reset { $0.hashDelay = 100_000 }
        let dir = try cache(age: 7 * 3600)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fetcher = fetcher(dir)

        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 {
                group.addTask { try await fetcher.getPlayer().hash }
            }
            for try await hash in group {
                #expect(hash == "feedf00d")
            }
        }
        #expect(StubYouTube.current.hashRequests == 1)
    }

    @Test("An error page is never cached as the player")
    func errorPageIsRejected() async throws {
        StubYouTube.reset {
            $0.hash = "beefcafe"
            $0.playerStatus = 404
        }
        let dir = try cache(age: 7 * 3600)
        defer { try? FileManager.default.removeItem(at: dir) }

        await #expect(throws: HttpError.self) { try await fetcher(dir).getPlayer() }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("player_beefcafe.js").path))
    }
}
