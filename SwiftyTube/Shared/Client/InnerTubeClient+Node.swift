//
//  InnerTubeClient+Node.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

/// The same requests as `browse`, `search` and `next`, read as a `JSONNode`.
/// Callers that ask for the same page at the same time share one download
public extension InnerTubeClient {
    /// - Parameter query: Searches within a channel, with its Search tab's `params`
    func browseNode(
        browseId: String? = nil,
        params: String? = nil,
        query: String? = nil,
        continuation: String? = nil,
        formData: [String: Any]? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil,
        poToken: String? = nil
    ) async throws -> JSONNode {
        let body = browseBody(
            browseId: browseId, params: params, query: query, continuation: continuation,
            formData: formData, client: client, locale: locale, poToken: poToken
        )
        return try await sharedNode(endpoint: "browse", body: body, client: client)
    }

    func searchNode(
        query: String,
        params: String? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        let body = searchBody(query: query, params: params, continuation: continuation, client: client, locale: locale)
        return try await sharedNode(endpoint: "search", body: body, client: client)
    }

    func nextNode(
        videoId: String? = nil,
        playlistId: String? = nil,
        index: Int? = nil,
        continuation: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> JSONNode {
        let body = nextBody(
            videoId: videoId, playlistId: playlistId, index: index, continuation: continuation, client: client, locale: locale
        )
        return try await sharedNode(endpoint: "next", body: body, client: client)
    }
}

extension InnerTubeClient {
    /// `post`, read as a `JSONNode`
    func postNode(endpoint: String, body: [String: Any], client: YouTubeClient?) async throws -> JSONNode {
        let data = try await postData(endpoint: endpoint, body: body, client: client)
        let node = data.count > Self.offActorParseThreshold ? try await Self.nodeOffActor(data) : try JSONNode(data)
        // Every response carries the visitor id; keep the latest for later calls
        if let visitorData = node.at("responseContext", "visitorData")?.string { auth.visitorData = visitorData }
        return node
    }

    /// Reads on the global executor, not the actor
    private nonisolated static func nodeOffActor(_ data: Data) async throws -> JSONNode {
        try JSONNode(data)
    }
}
