//
//  InnerTubeClient+Recommendations.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// The next batch of a watch page's related videos, from
    /// `YouTubeWatch.continuation` or the previous batch's `continuation`.
    func moreRelatedVideos(
        continuation: String,
        client: YouTubeClient? = nil
    ) async throws -> YouTubeRelatedPage {
        let json = try await next(continuation: continuation, client: client)
        return YouTubeWatchParser.relatedPage(in: json)
    }

    /// Sends a row's feedback, such as "Not interested", or takes it back
    /// with `undo: true`. Signed-in only. Returns whether YouTube reports
    /// the feedback as processed; throws `decodingFailed` when there is no
    /// token to send.
    @discardableResult
    func sendFeedback(
        _ feedback: YouTubeFeedback,
        undo: Bool = false,
        client: YouTubeClient? = nil
    ) async throws -> Bool {
        guard let token = undo ? feedback.undoToken : feedback.token, !token.isEmpty else {
            throw InnerTubeError.decodingFailed
        }
        let json = try await self.feedback(tokens: [token], client: client)
        let responses = json["feedbackResponses"] as? [[String: Any]] ?? []
        return responses.allSatisfy { $0["isProcessed"] as? Bool != false }
    }
}
