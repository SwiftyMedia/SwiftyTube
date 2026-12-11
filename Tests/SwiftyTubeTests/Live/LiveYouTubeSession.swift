//
//  LiveYouTubeSession.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

@testable import SwiftyTube

enum LiveLoginError: Error, LocalizedError {
    case missingCredentials
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Live tests need a cookie in .live-tests/live-config.json (or YOUTUBE_LIVE_COOKIE). "
                + "Copy all as cURL on a signed-in music.youtube.com tab, then run python3 Scripts/import-live-cookie.py"
        case .rejected(let detail):
            return "The supplied cookies were rejected: \(detail)"
        }
    }
}

@MainActor
final class LiveYouTubeSession {
    static let shared = LiveYouTubeSession()

    /// One sign-in check for the whole run, shared by every test that asks, even at once
    private var signIn: Task<(client: InnerTubeClient, config: LiveYouTubeConfig), Error>?

    func authenticatedClient() async throws -> (client: InnerTubeClient, config: LiveYouTubeConfig) {
        if let signIn {
            return try await signIn.value
        }
        let task = Task { try await Self.signIn() }
        signIn = task
        return try await task.value
    }

    private static func signIn() async throws -> (client: InnerTubeClient, config: LiveYouTubeConfig) {
        let config = try LiveYouTubeConfig.load()
        guard let cookie = config.cookie?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cookie.isEmpty else {
            throw LiveLoginError.missingCredentials
        }

        let auth = try SessionImporter.importSession(
            from: cookie,
            authUserIndex: config.authUser
        )
        let client = InnerTubeClient(config: .music, auth: auth)
        try await prepare(client)
        guard await isSignedIn(client) else {
            throw LiveLoginError.rejected(
                "account/account_menu answers as a guest, so the cookie has expired, is missing some, "
                    + "or authUser points at another account. Copy all as cURL on a signed-in "
                    + "music.youtube.com tab, then run python3 Scripts/import-live-cookie.py"
            )
        }
        return (client, config)
    }

    private static func prepare(_ client: InnerTubeClient) async throws {
        _ = try? await client.ensureVisitorData()
    }

    private static func isSignedIn(_ client: InnerTubeClient) async -> Bool {
        guard let info = try? await client.accountInfo() else { return false }
        return !info.name.isEmpty && info.name != "Guest"
    }
}
