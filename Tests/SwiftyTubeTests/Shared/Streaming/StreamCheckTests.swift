//
//  StreamCheckTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers the Range check by path: /ok 206, /gone 403, anything else no answer
private final class StubCheck: URLProtocol, @unchecked Sendable {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let client else { return }
        let status: Int? = switch url.path {
        case "/ok": 206
        case "/gone": 403
        default: nil
        }
        guard let status else {
            client.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(count: status == 206 ? 1024 : 0))
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Stream checks")
struct StreamCheckTests {
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubCheck.self]
        return URLSession(configuration: config)
    }()

    @Test("A refusal, an opening URL and no answer are told apart")
    func outcomes() async {
        #expect(await StreamResolver.checkStream(url: "https://stub.test/ok", session: session) == .opens)
        #expect(await StreamResolver.checkStream(url: "https://stub.test/gone", session: session) == .refused(status: 403))
        #expect(await StreamResolver.checkStream(url: "https://stub.test/offline", session: session) == .unreachable)
        #expect(await StreamResolver.validateStream(url: "https://stub.test/ok", session: session))
        #expect(!(await StreamResolver.validateStream(url: "https://stub.test/gone", session: session)))
    }
}
