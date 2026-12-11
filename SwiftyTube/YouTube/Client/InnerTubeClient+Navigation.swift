//
//  InnerTubeClient+Navigation.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// Resolves a youtube.com link (`navigation/resolve_url`); `endpoint` is the browse or watch call to make
    func resolveURL(
        _ url: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "url": url
        ]
        return try await post(endpoint: "navigation/resolve_url", body: body, client: client)
    }

    /// The channel id (`UC…`) a youtube.com/@handle link points to
    func resolveChannelId(
        _ url: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> String? {
        let json = try await resolveURL(url, client: client, locale: locale)
        guard let browseId = InnerTubeDecode.string(at: ["endpoint", "browseEndpoint", "browseId"], in: json),
              browseId.hasPrefix("UC") else { return nil }
        return browseId
    }
}
