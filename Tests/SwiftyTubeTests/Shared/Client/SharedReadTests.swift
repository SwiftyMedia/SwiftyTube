//
//  SharedReadTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Holds page requests open until the test answers them. Anything else gets `{}` at once, but for one path a test can hold too
private final class HeldPages: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var open: [HeldPages] = []
    nonisolated(unsafe) private static var sentPaths: [String] = []
    nonisolated(unsafe) private static var stoppedCount = 0
    nonisolated(unsafe) private static var heldPath: String?
    nonisolated(unsafe) private static var heldChange: HeldPages?

    static func reset(holding path: String? = nil) {
        lock.withLock {
            heldPath = path
            heldChange = nil
            open = []
            sentPaths = []
            stoppedCount = 0
        }
    }

    static var pages: Int { lock.withLock { sentPaths.filter(isPage).count } }
    static var others: Int { lock.withLock { sentPaths.filter { !isPage($0) }.count } }
    /// Requests that were cancelled before their answer
    static var stopped: Int { lock.withLock { stoppedCount } }

    /// Answers the oldest open request, or fails it
    static func answer(_ title: String, status: Int = 200) {
        lock.withLock { open.isEmpty ? nil : open.removeFirst() }?.reply(#"{"title":"\#(title)"}"#, status: status)
    }

    static var isHoldingChange: Bool { lock.withLock { heldChange != nil } }
    static func answerChange() { lock.withLock { heldChange }?.reply("{}", status: 200) }

    private static func isPage(_ path: String) -> Bool { ["/browse", "/search", "/next"].contains { path.hasSuffix($0) } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let isHeld = Self.lock.withLock {
            Self.sentPaths.append(path)
            if Self.isPage(path) {
                Self.open.append(self)
            } else if path == Self.heldPath {
                Self.heldChange = self
            } else {
                return false
            }
            return true
        }
        if !isHeld { reply("{}", status: 200) }
    }

    override func stopLoading() {
        Self.lock.withLock {
            guard let index = Self.open.firstIndex(where: { $0 === self }) else { return }
            Self.open.remove(at: index)
            Self.stoppedCount += 1
        }
    }

    private func reply(_ body: String, status: Int) {
        guard let url = request.url, let client else { return }
        // Where a song upload's second request goes
        let headers = ["X-Goog-Upload-URL": "https://upload.youtube.com/upload/session"]
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

/// Something that makes a running read out of date
enum AccountChange: CaseIterable {
    case like, playlistEdit, playbackPing, watchtimePing, songUpload, signIn, savedSession

    static let requests: [Self] = [.like, .playlistEdit, .playbackPing, .watchtimePing, .songUpload]

    var path: String? {
        switch self {
        case .like: "/youtubei/v1/like/like"
        case .playlistEdit: "/youtubei/v1/playlist/create"
        case .playbackPing: "/api/stats/playback"
        case .watchtimePing: "/api/stats/watchtime"
        case .songUpload: "/upload/session"
        case .signIn, .savedSession: nil
        }
    }

    func make(on tube: InnerTubeClient) async throws {
        switch self {
        case .like: _ = try await tube.like(videoId: "abcdefghijk")
        case .playlistEdit: _ = try await tube.createPlaylist(title: "Gym")
        case .playbackPing:
            try await tube.registerPlayback(trackingUrl: "https://s.youtube.com/api/stats/playback?docid=abcdefghijk")
        case .watchtimePing:
            try await tube.sendWatchtimeBeacon(RequestBuilder.WatchtimeBeacon(
                config: .youtube, trackingUrl: "https://www.youtube.com/api/stats/watchtime?docid=abcdefghijk", xsrfToken: "stub",
                cfg: YouTubeYtcfg(), client: .web, auth: .guest, videoId: "abcdefghijk", watchedSeconds: 5, durationSeconds: 60
            ))
        case .songUpload:
            let song = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp3")
            try Data("song".utf8).write(to: song)
            defer { try? FileManager.default.removeItem(at: song) }
            try await tube.uploadSong(fileURL: song)
        case .signIn: await tube.updateAuth(.guest)
        case .savedSession: await tube.loadState(from: NoSession())
        }
    }

    private struct NoSession: AuthStateProvider {
        func cookies() async -> [String: String] { [:] }
        func sapisid() async -> String? { nil }
        func visitorData() async -> String? { nil }
        func dataSyncId() async -> String? { nil }
    }
}

@Suite("Shared reads", .serialized)
struct SharedReadTests {
    private let tube = InnerTubeClient(
        config: .youtube,
        auth: AuthState(cookies: ["SAPISID": "stub"], sapisid: "stub"),
        protocolClasses: [HeldPages.self]
    )

    init() { HeldPages.reset() }

    private func title(of page: JSONNode) -> String? { page["title"]?.string }

    private func watchPage(_ videoId: String = "abcdefghijk") -> Task<String?, any Error> {
        Task { title(of: try await tube.nextNode(videoId: videoId, client: .web)) }
    }

    /// Waits for `isTrue`, for a second at most
    private func wait(until isTrue: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await isTrue() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await isTrue()
    }

    /// Waits until this many callers are waiting for running reads
    private func callers(_ count: Int) async -> Bool {
        await wait { await tube.sharedReads.values.reduce(0) { $0 + $1.callers.count } == count }
    }

    @Test("Two callers get one download's answer, and the next asks again")
    func twoCallers() async throws {
        let first = watchPage()
        let second = watchPage()
        #expect(await callers(2))
        #expect(await wait { HeldPages.pages == 1 })
        HeldPages.answer("One")
        #expect(try await first.value == "One")
        #expect(try await second.value == "One")
        #expect(await tube.sharedReads.isEmpty)
        #expect(await tube.joinableReads.isEmpty)

        let later = watchPage()
        #expect(await wait { HeldPages.pages == 2 })
        HeldPages.answer("Two")
        #expect(try await later.value == "Two")
    }

    @Test("Requests that differ in anything are sent apart")
    func differentRequests() async throws {
        // The same body as `.web`, but sent without the account
        let web = YouTubeClient.web
        let signedOutWeb = YouTubeClient(
            clientName: web.clientName, clientVersion: web.clientVersion, clientId: web.clientId, userAgent: web.userAgent,
            includeUserAgentInContext: true, osName: web.osName, osVersion: web.osVersion, platform: web.platform
        )
        let reads: [Task<JSONNode, any Error>] = [
            Task { try await tube.nextNode(videoId: "abcdefghijk", client: signedOutWeb) },
            Task { try await tube.nextNode(videoId: "abcdefghijk", client: .web) },
            Task { try await tube.nextNode(videoId: "lmnopqrstuv", client: .web) },
            Task { try await tube.nextNode(videoId: "abcdefghijk", client: .webRemix) },
            Task { try await tube.nextNode(videoId: "abcdefghijk", client: .web, locale: YouTubeLocale(gl: "DE", hl: "de")) },
            Task { try await tube.searchNode(query: "cats", client: .web) },
            Task { try await tube.browseNode(query: "cats", client: .web) }
        ]
        #expect(await wait { HeldPages.pages == reads.count })
        for read in reads { read.cancel() }
        #expect(await wait { HeldPages.stopped == reads.count })
    }

    @Test("A caller that leaves is let go at once, and the other still gets the page", arguments: [0, 1])
    func oneLeaves(_ leaving: Int) async throws {
        let reads = [watchPage(), watchPage()]
        #expect(await callers(2))
        #expect(await wait { HeldPages.pages == 1 })
        reads[leaving].cancel()
        let error = await #expect(throws: URLError.self) { try await reads[leaving].value }
        #expect(error?.code == .cancelled)
        #expect(HeldPages.stopped == 0)
        HeldPages.answer("Page")
        #expect(try await reads[1 - leaving].value == "Page")
        #expect(HeldPages.pages == 1)
    }

    @Test("When the last caller leaves the download stops, and a new caller starts its own")
    func bothLeave() async throws {
        let reads = [watchPage(), watchPage()]
        #expect(await callers(2))
        #expect(await wait { HeldPages.pages == 1 })
        for read in reads { read.cancel() }
        for read in reads { await #expect(throws: URLError.self) { try await read.value } }
        #expect(await wait { HeldPages.stopped == 1 })
        #expect(await tube.joinableReads.isEmpty)

        let next = watchPage()
        #expect(await wait { HeldPages.pages == 2 })
        HeldPages.answer("New")
        #expect(try await next.value == "New")
    }

    @Test("A caller that was cancelled before asking sends nothing")
    func cancelledFirst() async {
        let read = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await tube.nextNode(videoId: "abcdefghijk", client: .web)
        }
        read.cancel()
        let error = await #expect(throws: URLError.self) { try await read.value }
        #expect(error?.code == .cancelled)
        #expect(HeldPages.pages == 0)
    }

    @Test("A reload after a change asks again, and the first caller keeps its own answer", arguments: AccountChange.allCases)
    func reloadAfterChange(_ change: AccountChange) async throws {
        let before = watchPage()
        #expect(await wait { HeldPages.pages == 1 })
        try await change.make(on: tube)
        let reload = watchPage()
        #expect(await wait { HeldPages.pages == 2 })
        // Two callers after the change share the new download
        let another = watchPage()
        #expect(await callers(3))
        HeldPages.answer("Old")
        #expect(try await before.value == "Old")
        // The old one ending must not stop others joining the new one
        let last = watchPage()
        #expect(await callers(3))
        HeldPages.answer("New")
        #expect(try await reload.value == "New")
        #expect(try await another.value == "New")
        #expect(try await last.value == "New")
        #expect(HeldPages.pages == 2)
    }

    @Test("Reads from before, during and after a change are all sent apart", arguments: AccountChange.requests)
    func readsAroundChange(_ change: AccountChange) async throws {
        HeldPages.reset(holding: change.path)
        let before = watchPage()
        #expect(await wait { HeldPages.pages == 1 })
        let changing = Task { try await change.make(on: tube) }
        #expect(await wait { HeldPages.isHoldingChange })
        let during = watchPage()
        #expect(await wait { HeldPages.pages == 2 })
        HeldPages.answerChange()
        try await changing.value
        let after = watchPage()
        #expect(await wait { HeldPages.pages == 3 })
        for title in ["Before", "During", "After"] { HeldPages.answer(title) }
        #expect(try await before.value == "Before")
        #expect(try await during.value == "During")
        #expect(try await after.value == "After")
    }

    @Test("Another read doesn't stop callers joining")
    func readInBetween() async throws {
        let first = watchPage()
        #expect(await wait { HeldPages.pages == 1 })
        _ = try await tube.unseenNotificationCountNode()
        let second = watchPage()
        #expect(await callers(2))
        HeldPages.answer("Page")
        #expect(try await first.value == "Page")
        #expect(try await second.value == "Page")
        #expect(HeldPages.pages == 1)
    }

    @Test("Everyone gets the error when the download fails")
    func failure() async throws {
        let reads = [watchPage(), watchPage()]
        #expect(await callers(2))
        #expect(await wait { HeldPages.pages == 1 })
        HeldPages.answer("No", status: 404)
        for read in reads { await #expect(throws: InnerTubeError.self) { try await read.value } }
        #expect(await tube.sharedReads.isEmpty)
    }

    @Test("Two identical likes are both sent")
    func changesAreNeverShared() async throws {
        async let first = tube.like(videoId: "abcdefghijk")
        async let second = tube.like(videoId: "abcdefghijk")
        _ = try await (first, second)
        #expect(HeldPages.others == 2)
    }
}
