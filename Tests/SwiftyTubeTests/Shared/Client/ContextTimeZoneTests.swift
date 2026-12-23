//
//  ContextTimeZoneTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Keeps the last request's JSON body and answers `{}`
private final class StubCapture: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastBody: [String: Any]?

    static var body: [String: Any]? { lock.withLock { lastBody } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let json = try? JSONSerialization.jsonObject(with: Self.bodyData(of: request)) as? [String: Any]
        Self.lock.withLock { Self.lastBody = json }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data("{}".utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        var data = Data()
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

@Suite("Request context time zone")
struct ContextTimeZoneTests {
    @Test("A signed-in playlist browse sends the client's time zone, which podcast playlists need")
    func podcastPlaylistBrowseCarriesTimeZone() async throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var config = SwiftyTubeConfig.youtube
        config.timeZone = tokyo
        let auth = AuthState(cookies: ["SAPISID": "stub"], sapisid: "stub")
        let innerTube = InnerTubeClient(config: config, auth: auth, protocolClasses: [StubCapture.self])

        _ = try await innerTube.browseNode(
            browseId: YouTubeFeeds.playlistBrowseId("PL7Jmz7UMvd9E-E1ZXCe-SnYHBVCN1gvq1"),
            client: .web
        )

        let body = try #require(StubCapture.body)
        let context = try #require(body["context"] as? [String: Any])
        let client = try #require(context["client"] as? [String: Any])
        #expect(body["browseId"] as? String == "VLPL7Jmz7UMvd9E-E1ZXCe-SnYHBVCN1gvq1")
        #expect(client["clientName"] as? String == "WEB")
        #expect(client["timeZone"] as? String == "Asia/Tokyo")
        #expect(client["utcOffsetMinutes"] as? Int == 540)
    }

    @Test("Every client's context carries the configured time zone")
    func everyClientCarriesTimeZone() async throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        var config = SwiftyTubeConfig.music
        config.timeZone = newYork
        let innerTube = InnerTubeClient(config: config, auth: .guest)
        for client in [YouTubeClient.web, .webRemix, .iOS, .tvHtml5] {
            let context = await innerTube.contextDict(client: client, locale: nil)
            let clientDict = try #require(context["client"] as? [String: Any])
            #expect(clientDict["timeZone"] as? String == "America/New_York")
            #expect(clientDict["utcOffsetMinutes"] as? Int == newYork.secondsFromGMT() / 60)
        }
    }
}
