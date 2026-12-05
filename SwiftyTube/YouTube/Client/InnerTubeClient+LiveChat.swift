//
//  InnerTubeClient+LiveChat.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension InnerTubeClient {
    /// One poll of a live stream's chat. Start with `YouTubeWatch.liveChat`
    /// (when it isn't a replay) or a `LiveChatViewOption`, then keep passing
    /// the page's `continuation` until it comes back nil.
    public func liveChat(
        continuation: String,
        client: YouTubeClient? = .web
    ) async throws -> LiveChatPage {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: nil),
            "continuation": continuation
        ]
        let json = try await post(endpoint: "live_chat/get_live_chat", body: body, client: client)
        return LiveChatParser.page(in: json)
    }

    /// A batch of a finished stream's chat replay. Start with a replay
    /// `YouTubeWatch.liveChat` (or a view option) at the current position,
    /// then pass `continuation` for the next batch, or `seekContinuation`
    /// with the new position after a seek. `playerOffset` is in seconds.
    public func liveChatReplay(
        continuation: String,
        playerOffset: TimeInterval,
        client: YouTubeClient? = .web
    ) async throws -> LiveChatReplayPage {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: nil),
            "continuation": continuation,
            "currentPlayerState": ["playerOffsetMs": String(Int(max(playerOffset, 0) * 1000))]
        ]
        let json = try await post(endpoint: "live_chat/get_live_chat_replay", body: body, client: client)
        return LiveChatParser.replayPage(in: json)
    }

    /// Posts a chat message as the signed-in account. `params` comes from
    /// `LiveChatPage.input`. Returns the message as YouTube echoed it.
    @discardableResult
    public func sendLiveChatMessage(
        _ text: String,
        params: String,
        client: YouTubeClient? = .web
    ) async throws -> LiveChatMessage? {
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: nil),
            "params": params,
            "richMessage": ["textSegments": [["text": text]]],
            "clientMessageId": UUID().uuidString
        ]
        let json = try await post(endpoint: "live_chat/send_message", body: body, client: client)
        return LiveChatParser.sentMessage(in: json)
    }
}
