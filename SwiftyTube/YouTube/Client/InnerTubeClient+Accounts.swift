//
//  InnerTubeClient+Accounts.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

public extension InnerTubeClient {
    /// youtube.com's "All channels" switcher: the account's own channel and its brand channels; `YouTubeAccountsParser` reads it
    func accountsList(client: YouTubeClient? = nil, locale: YouTubeLocale? = nil) async throws -> [String: Any] {
        let client = client ?? .web
        let body: [String: Any] = [
            "context": contextDict(client: client, locale: locale),
            "requestType": "ACCOUNTS_LIST_REQUEST_TYPE_CHANNEL_SWITCHER",
            "callCircumstance": "SWITCHING_USERS_FULL"
        ]
        return try await post(endpoint: "account/accounts_list", body: body, client: client)
    }
}
