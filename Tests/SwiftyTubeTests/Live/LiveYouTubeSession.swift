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
            return "Live tests need a cookie string in .live-tests/live-config.json (or YOUTUBE_LIVE_COOKIE)."
        case .rejected(let detail):
            return "The supplied cookies were rejected: \(detail)"
        }
    }
}

@MainActor
final class LiveYouTubeSession {
    static let shared = LiveYouTubeSession()

    private var client: InnerTubeClient?
    private var config: LiveYouTubeConfig?

    func authenticatedClient() async throws -> (client: InnerTubeClient, config: LiveYouTubeConfig) {
        if let client, let config {
            return (client, config)
        }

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
                "account/account_menu still looks anonymous — the cookie string is expired or incomplete"
            )
        }

        self.client = client
        self.config = config
        return (client, config)
    }

    private func prepare(_ client: InnerTubeClient) async throws {
        _ = try? await client.ensureVisitorData()
    }

    private func isSignedIn(_ client: InnerTubeClient) async -> Bool {
        guard let info = try? await client.accountInfo() else { return false }
        return !info.name.isEmpty && info.name != "Guest"
    }
}
