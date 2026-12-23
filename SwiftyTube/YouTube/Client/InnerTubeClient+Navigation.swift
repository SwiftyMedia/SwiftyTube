//
//  InnerTubeClient+Navigation.swift
//  SwiftyTube
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// Resolves a youtube.com link (`navigation/resolve_url`); `endpoint` is the browse or watch call to make
    @available(*, deprecated, renamed: "resolveURLNode")
    func resolveURL(
        _ url: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        try await post(endpoint: "navigation/resolve_url", body: resolveBody(url, client, locale), client: client)
    }

    /// `resolveURL`, read as a `JSONNode`
    func resolveURLNode(
        _ url: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        try await postNode(endpoint: "navigation/resolve_url", body: resolveBody(url, client, locale), client: client)
    }

    private func resolveBody(_ url: String, _ client: YouTubeClient?, _ locale: YouTubeLocale?) -> [String: Any] {
        ["context": contextDict(client: client, locale: locale), "url": url]
    }

    /// The channel id (`UC…`) a youtube.com/@handle link points to
    func resolveChannelId(
        _ url: String,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> String? {
        let json = try await resolveURLNode(url, client: client, locale: locale)
        return json.at("endpoint", "browseEndpoint", "browseId")?.string.flatMap { $0.hasPrefix("UC") ? $0 : nil }
    }
}
