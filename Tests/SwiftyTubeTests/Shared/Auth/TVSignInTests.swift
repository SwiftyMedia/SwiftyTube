//
//  TVSignInTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

/// Answers Google's OAuth endpoints from a queue of JSON replies and records the bodies sent
private final class OAuthStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String] = []
    nonisolated(unsafe) private static var sent: [[String: Any]] = []

    static func reset(_ replies: [String]) {
        lock.withLock {
            self.replies = replies
            sent = []
        }
    }

    static var bodies: [[String: Any]] { lock.withLock { sent } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let reply = Self.lock.withLock { () -> String in
            Self.sent.append(body)
            return Self.replies.isEmpty ? "{}" : Self.replies.removeFirst()
        }
        // "!lost" drops the connection
        if reply == "!lost" {
            client.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let status = reply.hasPrefix("<") ? 503 : reply.contains(#""error""#) ? 428 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(reply.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

@Suite("TV sign-in", .serialized)
struct TVSignInTests {
    private func signIn() -> TVSignIn {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OAuthStub.self]
        return TVSignIn(session: URLSession(configuration: config)) { _ in }
    }

    private let code = #"{"device_code":"dev-1","user_code":"ABC-DEF","verification_url":"https://www.google.com/device","expires_in":1800,"interval":5}"#

    @Test("A code, then tokens once the user approves")
    func approve() async throws {
        OAuthStub.reset([
            code,
            #"{"error":"authorization_pending"}"#,
            #"{"error":"slow_down"}"#,
            #"{"access_token":"at-1","refresh_token":"rt-1","expires_in":3599,"token_type":"Bearer"}"#
        ])
        let signIn = signIn()
        let deviceCode = try await signIn.requestCode()
        #expect(deviceCode.userCode == "ABC-DEF")
        #expect(deviceCode.verificationURL.absoluteString == "https://www.google.com/device")

        let tokens = try await signIn.waitForTokens(deviceCode)
        #expect(tokens.accessToken == "at-1")
        #expect(tokens.refreshToken == "rt-1")
        #expect(!tokens.isExpiring())

        let bodies = OAuthStub.bodies
        #expect(bodies.first?["client_id"] as? String == TVSignIn.clientId)
        #expect(bodies.first?["scope"] as? String == TVSignIn.scope)
        #expect(bodies.last?["code"] as? String == "dev-1")
        #expect(bodies.last?["grant_type"] as? String == "http://oauth.net/grant_type/device/1.0")
    }

    @Test("Hostile intervals and lifetimes are kept in range instead of trapping")
    func hostileNumbers() async throws {
        #expect(TVSignIn.seconds(1e300, default: 5, in: 1 ... 60) == 60)
        #expect(TVSignIn.seconds(-3, default: 5, in: 1 ... 60) == 1)
        #expect(TVSignIn.seconds("inf", default: 5, in: 1 ... 60) == 5)
        #expect(TVSignIn.seconds("nan", default: 5, in: 1 ... 60) == 5)
        #expect(TVSignIn.seconds(nil, default: 5, in: 1 ... 60) == 5)

        OAuthStub.reset([#"{"device_code":"d","user_code":"U","verification_url":"https://www.google.com/device","expires_in":1e300,"interval":1e300}"#])
        let deviceCode = try await signIn().requestCode()
        #expect(deviceCode.interval == .seconds(60))
        #expect(deviceCode.expiresAt.timeIntervalSinceNow <= 86400)
    }

    @Test("A dropped connection or an error page while waiting doesn't lose an approved code")
    func transientPollFailures() async throws {
        OAuthStub.reset([
            code,
            "!lost",
            "<html>Service Unavailable</html>",
            #"{"access_token":"at-2","refresh_token":"rt-2","expires_in":3599,"token_type":"Bearer"}"#
        ])
        let signIn = signIn()
        let deviceCode = try await signIn.requestCode()
        let tokens = try await signIn.waitForTokens(deviceCode)
        #expect(tokens.accessToken == "at-2")
    }

    @Test("A declined or expired code stops the wait")
    func declined() async throws {
        OAuthStub.reset([code, #"{"error":"access_denied"}"#])
        let signIn = signIn()
        let deviceCode = try await signIn.requestCode()
        await #expect(throws: TVSignIn.Failure.denied) { try await signIn.waitForTokens(deviceCode) }

        OAuthStub.reset([code, #"{"error":"expired_token"}"#])
        let next = try await signIn.requestCode()
        await #expect(throws: TVSignIn.Failure.codeExpired) { try await signIn.waitForTokens(next) }
    }

    @Test("Refreshing keeps the refresh token, and a revoked one means signing in again")
    func refresh() async throws {
        let tokens = TVSignIn.Tokens(accessToken: "old", refreshToken: "rt-1", expiresAt: .distantPast)
        #expect(tokens.isExpiring())

        OAuthStub.reset([#"{"access_token":"at-2","expires_in":3599}"#])
        let fresh = try await signIn().refresh(tokens)
        #expect(fresh.accessToken == "at-2")
        #expect(fresh.refreshToken == "rt-1")
        #expect(OAuthStub.bodies.first?["grant_type"] as? String == "refresh_token")

        OAuthStub.reset([#"{"error":"invalid_grant"}"#])
        await #expect(throws: TVSignIn.Failure.signedOut) { try await signIn().refresh(tokens) }
    }

    @Test("A TV token replaces the cookies on the request")
    func bearerRequest() {
        let auth = AuthState(cookies: ["SAPISID": "stub"], sapisid: "stub", authUserIndex: 1)
        let request = RequestBuilder.buildRequest(
            config: .music, endpoint: "player", body: [:], client: .tvHtml5, auth: auth, bearerToken: "at-1"
        )
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at-1")
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Goog-AuthUser") == nil)

        let cookies = RequestBuilder.buildRequest(config: .music, endpoint: "player", body: [:], client: .tvHtml5, auth: auth)
        #expect(cookies.value(forHTTPHeaderField: "Cookie") != nil)
        #expect(cookies.value(forHTTPHeaderField: "Authorization")?.hasPrefix("SAPISIDHASH") == true)
    }
}
