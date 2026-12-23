//
//  InnerTubeActorTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 07/12/2026.
//

import Foundation
import os
import Testing

@testable import SwiftyTube

/// Answers every request with a large (~6 MB) browse-style JSON body.
private final class StubLargeResponse: URLProtocol, @unchecked Sendable {
    static let itemCount = 24_000
    static let body: Data = makeBody()

    private static func makeBody() -> Data {
        let item: String = "{\"musicResponsiveListItemRenderer\":{\"flexColumns\":[{\"text\":{\"runs\":"
            + "[{\"text\":\"Song title\"}]}}],\"playlistItemData\":{\"videoId\":\"abcdefghijk\"},"
            + "\"thumbnail\":{\"url\":\"https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg\","
            + "\"width\":480,\"height\":360}}}"
        var json: String = "{\"responseContext\":{\"visitorData\":\"Cgt2aXNpdG9y\"},\"contents\":["
        json.reserveCapacity(item.utf8.count * itemCount + 128)
        for index in 0..<itemCount {
            if index > 0 { json += "," }
            json += item
        }
        json += "]}"
        return Data(json.utf8)
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Self.body)
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("InnerTubeClient actor")
struct InnerTubeActorTests {
    @Test("Parsing a large response does not hold up other calls on the client", arguments: [false, true])
    func parsingStaysOffTheActor(asNode: Bool) async throws {
        let innerTube = InnerTubeClient(config: .music, auth: .guest, protocolClasses: [StubLargeResponse.self])
        _ = StubLargeResponse.body
        let clock = ContinuousClock()
        let started = clock.now
        let done = OSAllocatedUnfairLock(initialState: false)
        let browse = Task { () throws -> Int in
            defer { done.withLock { $0 = true } }
            if asNode {
                let page = try await innerTube.browseNode(browseId: "FEmusic_home")
                return page["contents"].elements.reduce(0) { count, _ in count + 1 }
            }
            let json = try await innerTube.browse(browseId: "FEmusic_home")
            return (json["contents"] as? [Any])?.count ?? -1
        }

        var longestWait: Duration = .zero
        var probes = 0
        var finished = false
        while !finished || probes < 5 {
            let asked: ContinuousClock.Instant = clock.now
            _ = await innerTube.currentAuth()
            let waited: Duration = clock.now - asked
            if waited > longestWait { longestWait = waited }
            probes += 1
            finished = done.withLock { $0 }
            try await Task.sleep(nanoseconds: 1_000_000)
        }

        let count = try await browse.value
        let total: Duration = clock.now - started
        let size = StubLargeResponse.body.count / 1024
        print("browse of \(size) KB took \(total); longest wait on the client: \(longestWait) over \(probes) calls")
        #expect(count == StubLargeResponse.itemCount)
        #expect(await innerTube.currentAuth().visitorData == "Cgt2aXNpdG9y")
        #expect(longestWait < .milliseconds(20))
    }
}
