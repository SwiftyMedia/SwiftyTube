//
//  YouTubeAccountsParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// A channel the signed-in session can act as: the Google account's own, or a brand channel it manages
public struct YouTubeChannelIdentity: Sendable, Hashable, Identifiable {
    public var name: String
    public var handle: String?
    public var photoURL: String?
    /// The email, or the subscriber count
    public var byline: String?
    /// The one requests act as now
    public var isSelected: Bool
    /// Which Google account it belongs to (`X-Goog-AuthUser`)
    public var authUserIndex: Int
    /// Set for brand channels; requests send it as `AuthState.pageId`
    public var pageId: String?

    public var id: String { "\(authUserIndex)|\(pageId ?? "")" }

    public init(
        name: String,
        handle: String? = nil,
        photoURL: String? = nil,
        byline: String? = nil,
        isSelected: Bool = false,
        authUserIndex: Int = 0,
        pageId: String? = nil
    ) {
        self.name = name
        self.handle = handle
        self.photoURL = photoURL
        self.byline = byline
        self.isSelected = isSelected
        self.authUserIndex = authUserIndex
        self.pageId = pageId
    }
}

public enum YouTubeAccountsParser {
    /// Every switchable channel in an `account/accounts_list` response, in its order
    public static func channels(in page: JSONNode) -> [YouTubeChannelIdentity] {
        var channels: [YouTubeChannelIdentity] = []
        page.forEach(["accountItemRenderer", "accountItem"]) { row, _ in
            guard row["isDisabled"]?.bool != true, let name = row["accountName"]?.text, !name.isEmpty else { return true }
            let tokens = row.at("serviceEndpoint", "selectActiveIdentityEndpoint", "supportedTokens").elements
            let signin = tokens.compactMap { $0.at("accountSigninToken", "signinUrl")?.string }.first
            let query = signin.flatMap { URLComponents(string: $0)?.queryItems } ?? []
            let pageId = tokens.compactMap { $0.at("pageIdToken", "pageId")?.string }.first
                ?? query.first { $0.name == "pageid" }?.value
            channels.append(YouTubeChannelIdentity(
                name: name,
                handle: row["channelHandle"]?.text,
                photoURL: row["accountPhoto"]?.thumbnailURLWithScheme,
                byline: row["accountByline"]?.text,
                isSelected: row["isSelected"]?.bool ?? false,
                authUserIndex: query.first { $0.name == "authuser" }?.value.flatMap(Int.init) ?? 0,
                pageId: pageId.flatMap { $0.isEmpty ? nil : $0 }
            ))
            return true
        }
        return channels
    }
}
