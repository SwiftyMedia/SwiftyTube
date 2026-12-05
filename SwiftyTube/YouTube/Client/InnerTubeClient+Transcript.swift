//
//  InnerTubeClient+Transcript.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

// Transcript endpoint (`get_transcript`). Returns raw JSON.
public extension InnerTubeClient {
    /// Transcript segments for a video. `params` is the transcript
    /// continuation token from the watch `next` response's transcript button.
    /// `poToken` is needed by recent YouTube builds (FAILED_PRECONDITION
    /// otherwise); mint one with `PoTokenGenerator`.
    func transcript(
        params: String,
        poToken: String? = nil,
        client: YouTubeClient? = nil,
        locale: YouTubeLocale? = nil
    ) async throws -> [String: Any] {
        var body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "params": params
        ]
        if let poToken {
            body["serviceIntegrityDimensions"] = ["poToken": poToken]
        }
        return try await post(endpoint: "get_transcript", body: body, client: client)
    }
}
