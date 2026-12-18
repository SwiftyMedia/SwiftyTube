//
//  SabrProxyTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR proxy")
struct SabrProxyTests {
    /// Talks to the proxy over real loopback HTTP, as mpv does
    private let client: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        return URLSession(configuration: config)
    }()

    private func proxy(
        readahead: Int64 = 16 * 1024 * 1024,
        window: Int64 = 1024 * 1024,
        maxLiveTracks: Int = 4,
        sleep: @escaping @Sendable (Int64) async throws -> Void = { _ in }
    ) -> SabrProxy {
        var settings = SabrProxy.Settings()
        settings.readaheadBytes = readahead
        settings.fetchWindowBytes = window
        settings.maxLiveTracks = maxLiveTracks
        settings.sleep = sleep
        return SabrProxy(session: SabrStub.makeSession(), settings: settings)
    }

    private func get(_ url: URL, range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await client.data(for: request)
        return (data, try #require(response as? HTTPURLResponse))
    }

    @Test("The whole file plays from one URL with its full length", arguments: ["webm", "mp4"])
    func wholeFile(container: String) async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: container))
        let proxy = proxy()
        let url = try await proxy.load(try SabrFixture.bootstrap(file: server.file, host: server.host))
        defer { Task { await proxy.stop() } }
        #expect(url.host == "127.0.0.1")
        #expect(url.pathExtension == container)

        let (data, response) = try await get(url)
        #expect(response.statusCode == 200)
        #expect(response.value(forHTTPHeaderField: "Content-Length") == String(server.file.totalLength))
        #expect(response.value(forHTTPHeaderField: "Accept-Ranges") == "bytes")
        #expect(response.value(forHTTPHeaderField: "Content-Type") == (container == "mp4" ? "audio/mp4" : "audio/webm"))
        #expect([UInt8](data) == server.file.bytes)
    }

    @Test("Ranges come back as 206 with the right bytes: the head, an open end, a suffix")
    func ranges() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let proxy = proxy()
        let url = try await proxy.load(try SabrFixture.bootstrap(file: server.file, host: server.host))
        defer { Task { await proxy.stop() } }
        let bytes = server.file.bytes
        let total = bytes.count

        let (head, headResponse) = try await get(url, range: "bytes=0-99")
        #expect(headResponse.statusCode == 206)
        #expect(headResponse.value(forHTTPHeaderField: "Content-Range") == "bytes 0-99/\(total)")
        #expect([UInt8](head) == Array(bytes[0 ..< 100]))

        let middle = server.file.segments[2].start + 17
        let (open, openResponse) = try await get(url, range: "bytes=\(middle)-")
        #expect(openResponse.statusCode == 206)
        #expect(openResponse.value(forHTTPHeaderField: "Content-Length") == String(Int64(total) - middle))
        #expect([UInt8](open) == Array(bytes[Int(middle)...]))

        let (suffix, suffixResponse) = try await get(url, range: "bytes=-100")
        #expect(suffixResponse.value(forHTTPHeaderField: "Content-Range") == "bytes \(total - 100)-\(total - 1)/\(total)")
        #expect([UInt8](suffix) == Array(bytes[(total - 100)...]))

        let (_, past) = try await get(url, range: "bytes=\(total)-")
        #expect(past.statusCode == 416)
        #expect(past.value(forHTTPHeaderField: "Content-Range") == "bytes */\(total)")

        let (empty, headOnly) = try await get(url, method: "HEAD")
        #expect(headOnly.statusCode == 200 && empty.isEmpty)
        #expect(headOnly.value(forHTTPHeaderField: "Content-Length") == String(total))

        let (_, missing) = try await get(url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("999/x.webm"))
        #expect(missing.statusCode == 404)
    }

    @Test("A seek starts a SABR session at the indexed time of the segment holding the byte", arguments: ["webm", "mp4"])
    func seekUsesIndex(container: String) async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: container))
        server.segmentsPerResponse = 1
        // A tiny readahead holds the first session near the start, so a seek needs a session of its own
        let proxy = proxy(readahead: 1, window: 1)
        let url = try await proxy.load(try SabrFixture.bootstrap(file: server.file, host: server.host))
        defer { Task { await proxy.stop() } }

        let target = server.file.segments[5]
        let from = target.start + 100
        let to = server.file.segments[6].start + 50
        let (data, response) = try await get(url, range: "bytes=\(from)-\(to)")
        #expect(response.statusCode == 206)
        #expect([UInt8](data) == Array(server.file.bytes[Int(from) ... Int(to)]))

        let seek = server.requests.first { $0.playerTimeMs > 0 && $0.bufferedEnd == nil }
        #expect(seek?.playerTimeMs == target.startMs)
        // The session for the seek never asked for anything before the target segment
        #expect(!server.requests.contains { $0.playerTimeMs > 0 && $0.playerTimeMs < target.startMs && $0.bufferedEnd == nil })
    }

    @Test("Reading sequentially with a tiny readahead keeps one session going rather than restarting it")
    func sequentialReadKeepsSession() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        server.segmentsPerResponse = 1
        let proxy = proxy(readahead: 1, window: 64 * 1024)
        let url = try await proxy.load(try SabrFixture.bootstrap(file: server.file, host: server.host))
        defer { Task { await proxy.stop() } }

        let (data, _) = try await get(url)
        #expect([UInt8](data) == server.file.bytes)
        let fresh = server.requests.filter { $0.initializedItags.isEmpty || !$0.initializedItags.contains(server.itag) }
        #expect(fresh.count == 1)
    }

    @Test("Loading fails, and the URL is never handed out, when googlevideo refuses the stream")
    func loadFailure() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.status(403)])
        let proxy = proxy()
        await #expect(throws: SabrError.self) {
            _ = try await proxy.load(try SabrFixture.bootstrap(file: server.file, host: server.host))
        }
    }

    @Test("A zero content length counts as unknown, so the file length comes from the sidx")
    func zeroContentLength() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        let bootstrap = try SabrFixture.bootstrap(file: server.file, host: server.host, contentLength: "0")
        #expect(bootstrap.audioFormat.contentLength == nil)
        let proxy = proxy()
        let url = try await proxy.load(bootstrap)
        defer { Task { await proxy.stop() } }

        let (data, response) = try await get(url)
        #expect(response.value(forHTTPHeaderField: "Content-Length") == String(server.file.totalLength))
        #expect([UInt8](data) == server.file.bytes)
    }

    @Test("A cancelled load stops its track and the session behind it")
    func cancelledLoad() async throws {
        let server = FakeSabrServer(file: SabrTestFile(container: "webm"), scripts: [.status(503)])
        let sessionSleeping = TestGate()
        let sessionStopped = TestGate()
        // The retry after the 503 sleeps until the session is cancelled
        let proxy = proxy(sleep: { _ in
            sessionSleeping.open()
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                sessionStopped.open()
                throw error
            }
        })
        let bootstrap = try SabrFixture.bootstrap(file: server.file, host: server.host)
        let loading = Task { try await proxy.load(bootstrap) }
        #expect(await sessionSleeping.wait())
        loading.cancel()
        await #expect(throws: CancellationError.self) { _ = try await loading.value }
        #expect(await sessionStopped.wait(timeout: .seconds(5)))
        #expect(await proxy.liveTrackIds.isEmpty)
        #expect(server.requests.count == 1)
    }

    @Test("Loads that start together share one listener")
    func concurrentLoads() async throws {
        let first = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let second = FakeSabrServer(file: SabrTestFile(container: "mp4"))
        let proxy = proxy()
        defer { Task { await proxy.stop() } }
        async let firstURL = proxy.load(try SabrFixture.bootstrap(file: first.file, host: first.host))
        async let secondURL = proxy.load(try SabrFixture.bootstrap(file: second.file, host: second.host))
        let urls = try await [firstURL, secondURL]
        #expect(urls[0].port != nil)
        #expect(urls[0].port == urls[1].port)
        for (url, server) in zip(urls, [first, second]) {
            let (data, _) = try await get(url)
            #expect([UInt8](data) == server.file.bytes)
        }
    }

    @Test("isServing holds while a URL's track is known, retired or not, and ends when it is stopped")
    func isServing() async throws {
        let first = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let second = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let proxy = proxy(maxLiveTracks: 1)
        defer { Task { await proxy.stop() } }
        let firstURL = try await proxy.load(try SabrFixture.bootstrap(file: first.file, host: first.host))
        #expect(await proxy.isServing(firstURL))

        // Only one live track: the second load retires the first, which restarts on its next request
        let secondURL = try await proxy.load(try SabrFixture.bootstrap(file: second.file, host: second.host))
        #expect(await proxy.liveTrackIds == [try #require(Int(secondURL.pathComponents[2]))])
        #expect(await proxy.isServing(firstURL))
        #expect(await proxy.isServing(secondURL))

        var otherPort = try #require(URLComponents(url: firstURL, resolvingAgainstBaseURL: false))
        otherPort.port = (firstURL.port ?? 0) == 1 ? 2 : 1
        #expect(await !proxy.isServing(try #require(otherPort.url)))
        #expect(await !proxy.isServing(firstURL.deletingLastPathComponent().appendingPathComponent("x").appendingPathComponent("y")))
        #expect(await !proxy.isServing(try #require(URL(string: "https://127.0.0.1/sabr/1/x.webm"))))

        await proxy.stop(firstURL)
        #expect(await !proxy.isServing(firstURL))
        #expect(await proxy.isServing(secondURL))
        let (_, gone) = try await get(firstURL)
        #expect(gone.statusCode == 404)

        await proxy.stop()
        #expect(await !proxy.isServing(secondURL))
    }

    @Test("A restarted track's fetchers never reuse the IDs of the sessions it had before")
    func fetcherIdsAreUnique() async throws {
        let first = FakeSabrServer(file: SabrTestFile(container: "webm"))
        let second = FakeSabrServer(file: SabrTestFile(container: "webm"))
        // A tiny readahead holds each session open after the init segment
        let proxy = proxy(readahead: 1, window: 1, maxLiveTracks: 1)
        defer { Task { await proxy.stop() } }
        let firstURL = try await proxy.load(try SabrFixture.bootstrap(file: first.file, host: first.host))
        let firstId = try #require(Int(firstURL.pathComponents[2]))
        let before = await proxy.fetcherIds(of: firstId)
        #expect(!before.isEmpty)

        let secondURL = try await proxy.load(try SabrFixture.bootstrap(file: second.file, host: second.host))
        let secondIds = await proxy.fetcherIds(of: try #require(Int(secondURL.pathComponents[2])))
        #expect(before.isDisjoint(with: secondIds))

        // The HEAD restarts the first track
        let (_, head) = try await get(firstURL, method: "HEAD")
        #expect(head.statusCode == 200)
        let after = await proxy.fetcherIds(of: firstId)
        #expect(!after.isEmpty)
        #expect(after.isDisjoint(with: before.union(secondIds)))
    }

    @Test("Range headers parse as the player sends them")
    func rangeParsing() {
        #expect(SabrProxy.parseRange(nil, total: 100) == .full)
        #expect(SabrProxy.parseRange("bytes=0-", total: 100) == .partial(0 ... 99))
        #expect(SabrProxy.parseRange("bytes=10-19", total: 100) == .partial(10 ... 19))
        #expect(SabrProxy.parseRange("bytes=90-500", total: 100) == .partial(90 ... 99))
        #expect(SabrProxy.parseRange("bytes=-10", total: 100) == .partial(90 ... 99))
        #expect(SabrProxy.parseRange("bytes=-500", total: 100) == .partial(0 ... 99))
        #expect(SabrProxy.parseRange("bytes=100-", total: 100) == .unsatisfiable)
        #expect(SabrProxy.parseRange("bytes=-0", total: 100) == .unsatisfiable)
        #expect(SabrProxy.parseRange("bytes=5-1", total: 100) == .full)
        #expect(SabrProxy.parseRange("bytes=0-1,5-6", total: 100) == .full)
        #expect(SabrProxy.parseRange("items=0-1", total: 100) == .full)
    }
}

extension SabrProxy {
    var liveTrackIds: [Int] { tracks.keys.sorted() }

    func fetcherIds(of trackId: Int) -> Set<Int> {
        Set(tracks[trackId]?.fetchers.keys.map { $0 } ?? [])
    }
}
