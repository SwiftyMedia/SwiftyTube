//
//  HistoryRequestTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 22/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Keeps the last request's address and JSON body, and answers `{}`
private final class StubHistory: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastBody: [String: Any]?
    nonisolated(unsafe) private static var lastPath: String?

    static var body: [String: Any]? { lock.withLock { lastBody } }
    static var path: String? { lock.withLock { lastPath } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let json = try? JSONSerialization.jsonObject(with: Self.bodyData(of: request)) as? [String: Any]
        Self.lock.withLock {
            Self.lastBody = json
            Self.lastPath = url.path
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data("{}".utf8))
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

@Suite("Watch history and reminder requests", .serialized)
struct HistoryRequestTests {
    private let tube = InnerTubeClient(
        config: .youtube,
        auth: AuthState(cookies: ["SAPISID": "stub"], sapisid: "stub"),
        protocolClasses: [StubHistory.self]
    )

    @Test("A new playlist says who can see it only when asked to")
    func playlistPrivacy() async throws {
        _ = try await tube.createPlaylist(title: "Gym", privacy: .private, client: .web)
        #expect(StubHistory.path?.hasSuffix("/playlist/create") == true)
        #expect(StubHistory.body?["privacyStatus"] as? String == "PRIVATE")
        _ = try await tube.createPlaylist(title: "Gym", client: .web)
        #expect(StubHistory.body?["privacyStatus"] == nil)
    }

    @Test("A search sends its words as the query; YouTube ignores them in params")
    func search() async throws {
        _ = try await tube.history(query: "how to walk", client: .web)
        let body = try #require(StubHistory.body)
        #expect(body["browseId"] as? String == "FEhistory")
        #expect(body["query"] as? String == "how to walk")
        #expect(body["params"] == nil)
    }

    @Test("The next page is asked for by its continuation alone")
    func nextPage() async throws {
        _ = try await tube.history(query: "cats", continuation: "NEXT", client: .web)
        let body = try #require(StubHistory.body)
        #expect(body["continuation"] as? String == "NEXT")
        #expect(body["query"] == nil)
    }

    @Test("Notify me and its opposite go to their own endpoints", arguments: [true, false])
    func reminder(isOn: Bool) async throws {
        let event = YouTubeUpcomingEvent(addParams: "ADD", removeParams: "REMOVE")
        try await tube.setUpcomingReminder(event, isOn: isOn)
        #expect(StubHistory.path?.hasSuffix("notification/\(isOn ? "add" : "remove")_upcoming_event_reminder") == true)
        #expect(StubHistory.body?["params"] as? String == (isOn ? "ADD" : "REMOVE"))
    }
}
