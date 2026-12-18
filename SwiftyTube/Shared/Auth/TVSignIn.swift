//
//  TVSignIn.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

/// Signs in as the YouTube TV app with a code the user enters on another device; the app keeps the tokens
public struct TVSignIn: Sendable {
    /// What to show the user while they approve the sign-in on another device
    public struct DeviceCode: Sendable, Hashable {
        public let userCode: String
        public let verificationURL: URL
        let deviceCode: String
        let interval: Duration
        public let expiresAt: Date
    }

    public struct Tokens: Sendable, Hashable, Codable {
        public let accessToken: String
        public let refreshToken: String
        public let expiresAt: Date

        /// True once fewer than `margin` seconds are left
        public func isExpiring(within margin: TimeInterval = 60, now: Date = .now) -> Bool {
            expiresAt.timeIntervalSince(now) < margin
        }
    }

    public enum Failure: Error, LocalizedError, Sendable, Equatable {
        case denied
        case codeExpired
        /// The refresh token no longer works, so the user has to sign in again
        case signedOut
        case unexpected(String)

        public var errorDescription: String? {
            switch self {
            case .denied: "The sign-in was declined"
            case .codeExpired: "The code expired before it was entered"
            case .signedOut: "The TV sign-in ended; sign in again"
            case .unexpected(let detail): "TV sign-in failed: \(detail)"
            }
        }
    }

    // The YouTube TV app's public OAuth client, as YouTube's own TV page and yt-dlp use it
    static let clientId = "861556708454-d6dlm3lh05idd8npek18k6be8ba3oc68.apps.googleusercontent.com"
    static let clientSecret = "SboVhoG9s0rNafixCSGGKXAT"
    static let scope = "http://gdata.youtube.com https://www.googleapis.com/auth/youtube"
    static let codeURL = URL(string: "https://www.youtube.com/o/oauth2/device/code")!
    static let tokenURL = URL(string: "https://www.youtube.com/o/oauth2/token")!
    static let revokeURL = URL(string: "https://oauth2.googleapis.com/revoke")!

    private let session: URLSession
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(session: URLSession = .shared) {
        self.init(session: session) { try await Task.sleep(for: $0) }
    }

    init(session: URLSession, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.session = session
        self.sleep = sleep
    }

    /// Asks for a code to show the user
    public func requestCode() async throws -> DeviceCode {
        let reply = try await post(Self.codeURL, [
            "client_id": Self.clientId,
            "scope": Self.scope,
            "device_id": UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
            "device_model": "ytlr::"
        ])
        guard let userCode = reply["user_code"] as? String,
              let deviceCode = reply["device_code"] as? String,
              let verification = (reply["verification_url"] as? String).flatMap(URL.init(string:)) else {
            throw Failure.unexpected(reply["error"] as? String ?? "no code")
        }
        return DeviceCode(
            userCode: userCode,
            verificationURL: verification,
            deviceCode: deviceCode,
            interval: .seconds(Self.seconds(reply["interval"], default: 5, in: 1 ... 60)),
            expiresAt: Date().addingTimeInterval(Self.seconds(reply["expires_in"], default: 1800, in: 1 ... 86400))
        )
    }

    /// Waits until the user approves or declines the code; cancel the task to stop waiting
    public func waitForTokens(_ code: DeviceCode) async throws -> Tokens {
        var interval = code.interval
        while Date() < code.expiresAt {
            try await sleep(interval)
            let reply: [String: Any]
            do {
                reply = try await post(Self.tokenURL, [
                    "client_id": Self.clientId,
                    "client_secret": Self.clientSecret,
                    "code": code.deviceCode,
                    "grant_type": "http://oauth.net/grant_type/device/1.0"
                ])
            } catch let error as URLError where error.code != .cancelled {
                // A connection dropped while the user was away isn't their answer; ask again next round
                SwiftyTubeLog.debug("TV sign-in poll failed (\(error.code.rawValue)), asking again")
                continue
            } catch Failure.unexpected(Self.unreadableReply) {
                // Nor is an error page from an outage
                continue
            }
            switch reply["error"] as? String {
            case nil: return try Self.tokens(from: reply, keeping: nil)
            case "authorization_pending": continue
            case "slow_down": interval += .seconds(5)
            case "access_denied": throw Failure.denied
            case "expired_token": throw Failure.codeExpired
            case let error?: throw Failure.unexpected(error)
            }
        }
        throw Failure.codeExpired
    }

    /// A fresh access token for the same sign-in
    public func refresh(_ tokens: Tokens) async throws -> Tokens {
        let reply = try await post(Self.tokenURL, [
            "client_id": Self.clientId,
            "client_secret": Self.clientSecret,
            "refresh_token": tokens.refreshToken,
            "grant_type": "refresh_token"
        ])
        switch reply["error"] as? String {
        case nil: return try Self.tokens(from: reply, keeping: tokens.refreshToken)
        case "invalid_grant": throw Failure.signedOut
        case let error?: throw Failure.unexpected(error)
        }
    }

    /// Ends the sign-in on Google's side; failures are ignored since the app forgets the tokens anyway
    public func revoke(_ tokens: Tokens) async {
        var components = URLComponents(url: Self.revokeURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "token", value: tokens.refreshToken)]
        guard let url = components?.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        _ = try? await session.data(for: request)
    }

    private func post(_ url: URL, _ body: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: request)
        // Google answers OAuth errors with a 4xx and a JSON body, so the body decides
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure.unexpected(Self.unreadableReply)
        }
        return json
    }

    private static let unreadableReply = "unreadable reply"

    private static func tokens(from reply: [String: Any], keeping refreshToken: String?) throws -> Tokens {
        guard let access = reply["access_token"] as? String, !access.isEmpty,
              let refresh = reply["refresh_token"] as? String ?? refreshToken else {
            throw Failure.unexpected("no token")
        }
        let lifetime = seconds(reply["expires_in"], default: 3600, in: 0 ... 86400)
        return Tokens(accessToken: access, refreshToken: refresh, expiresAt: Date().addingTimeInterval(lifetime))
    }

    /// Seconds from a reply, kept inside `range`; `fallback` when absent, not a number or not finite
    static func seconds(_ value: Any?, default fallback: Double, in range: ClosedRange<Double>) -> Double {
        guard let number = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init),
              number.isFinite else { return fallback }
        return min(max(number, range.lowerBound), range.upperBound)
    }
}
