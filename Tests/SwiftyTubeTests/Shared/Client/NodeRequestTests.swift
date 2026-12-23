//
//  NodeRequestTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Keeps the last request's address and JSON body, and answers with `reply`
private final class StubReply: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastBody: NSDictionary?
    nonisolated(unsafe) private static var lastPath: String?
    nonisolated(unsafe) private static var nextReply = "{}"

    static var body: NSDictionary? { lock.withLock { lastBody } }
    static var path: String? { lock.withLock { lastPath } }
    static func answer(with reply: String) { lock.withLock { nextReply = reply } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let json = try? JSONSerialization.jsonObject(with: Self.bodyData(of: request)) as? NSDictionary
        let reply = Self.lock.withLock {
            Self.lastBody = json
            Self.lastPath = url.path
            return Self.nextReply
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(reply.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

@Suite("Node requests", .serialized)
struct NodeRequestTests {
    private let tube = InnerTubeClient(config: .youtube, auth: .guest, protocolClasses: [StubReply.self])
    private let locale = YouTubeLocale(gl: "DE", hl: "de")

    /// What each version of a call sent; the visitor id is left alone, so both start the same
    private func sent(_ call: () async throws -> Void) async throws -> (path: String?, body: NSDictionary) {
        StubReply.answer(with: "{}")
        try await call()
        return (StubReply.path, try #require(StubReply.body))
    }

    @Test("A page comes back readable, and its visitor id is kept")
    func reply() async throws {
        StubReply.answer(with: #"{"responseContext":{"visitorData":"VISITOR"},"title":{"runs":[{"text":"Hi"}]}}"#)
        let page = try await tube.browseNode(browseId: "FEwhat_to_watch")
        #expect(page["title"]?.text == "Hi")
        #expect(await tube.currentAuth().visitorData == "VISITOR")
        // A reply without one keeps the last
        StubReply.answer(with: "{}")
        _ = try await tube.nextNode(videoId: "abcdefghijk")
        #expect(await tube.currentAuth().visitorData == "VISITOR")
    }

    @Test("A reply that isn't a JSON object throws", arguments: ["<html></html>", "[1]", ""])
    func broken(_ reply: String) async throws {
        StubReply.answer(with: reply)
        await #expect(throws: InnerTubeError.self) { try await tube.searchNode(query: "cats") }
    }

    @Test("browseNode sends what browse sends")
    func browse() async throws {
        let old = try await sent {
            _ = try await tube.browse(
                browseId: "ID", params: "PARAMS", query: "QUERY", continuation: "NEXT",
                formData: ["key": "value"], client: .webRemix, locale: locale, poToken: "TOKEN"
            )
        }
        let new = try await sent {
            _ = try await tube.browseNode(
                browseId: "ID", params: "PARAMS", query: "QUERY", continuation: "NEXT",
                formData: ["key": "value"], client: .webRemix, locale: locale, poToken: "TOKEN"
            )
        }
        #expect(new.path == old.path)
        #expect(new.body == old.body)
        #expect(new.body.count == 7)
    }

    @Test("searchNode sends what search sends")
    func search() async throws {
        let old = try await sent {
            _ = try await tube.search(query: "cats", params: "PARAMS", continuation: "NEXT", client: .webRemix, locale: locale)
        }
        let new = try await sent {
            _ = try await tube.searchNode(query: "cats", params: "PARAMS", continuation: "NEXT", client: .webRemix, locale: locale)
        }
        #expect(new.path == old.path)
        #expect(new.body == old.body)
        #expect(new.body.count == 4)
    }

    @Test("nextNode sends what next sends")
    func next() async throws {
        let old = try await sent {
            _ = try await tube.next(
                videoId: "abcdefghijk", playlistId: "PL", index: 3, continuation: "NEXT", client: .webRemix, locale: locale
            )
        }
        let new = try await sent {
            _ = try await tube.nextNode(
                videoId: "abcdefghijk", playlistId: "PL", index: 3, continuation: "NEXT", client: .webRemix, locale: locale
            )
        }
        #expect(new.path == old.path)
        #expect(new.body == old.body)
        #expect(new.body.count == 5)
    }

    @Test("An outdated dictionary call still answers like the new one")
    func dictionaryVersions() async throws {
        StubReply.answer(with: #"{"contents":[{"videoRenderer":{"videoId":"abcdefghijk","title":{"simpleText":"Cats"}}}]}"#)
        let old = YouTubeFeedParser.videos(in: try await tube.browse(browseId: "ID"))
        let new = YouTubeFeedParser.videos(in: try await tube.browseNode(browseId: "ID"))
        #expect(old.map(\.title) == ["Cats"])
        #expect(old == new)
        let inbox = try await tube.notificationMenu()
        #expect(inbox.keys.sorted() == ["contents"])
    }
}
