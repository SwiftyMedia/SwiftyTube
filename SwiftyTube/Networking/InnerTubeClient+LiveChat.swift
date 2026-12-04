//
//  InnerTubeClient+LiveChat.swift
//  SwiftyTube
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation

extension InnerTubeClient {
    /// One poll of a live stream's chat. Start with
    /// `YouTubeWatch.liveChatContinuation` (or a `LiveChatViewOption`), then
    /// keep passing the page's `continuation` until it comes back nil.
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
