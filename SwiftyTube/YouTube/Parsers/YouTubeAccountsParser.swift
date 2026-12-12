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
    public static func channels(in json: [String: Any]) -> [YouTubeChannelIdentity] {
        var channels: [YouTubeChannelIdentity] = []
        YouTubeFeedParser.walk(json) { renderer, key in
            guard key == "accountItemRenderer" || key == "accountItem",
                  renderer["isDisabled"] as? Bool != true,
                  let name = InnerTubeDecode.runsTextTolerant(renderer["accountName"]), !name.isEmpty else { return }
            let tokens = InnerTubeDecode.array(
                at: ["serviceEndpoint", "selectActiveIdentityEndpoint", "supportedTokens"], in: renderer
            ) ?? []
            let signin = tokens.lazy.compactMap { InnerTubeDecode.string(at: ["accountSigninToken", "signinUrl"], in: $0) }.first
            let query = signin.flatMap { URLComponents(string: $0)?.queryItems } ?? []
            let pageId = tokens.lazy.compactMap { InnerTubeDecode.string(at: ["pageIdToken", "pageId"], in: $0) }.first
                ?? query.first { $0.name == "pageid" }?.value
            channels.append(YouTubeChannelIdentity(
                name: name,
                handle: InnerTubeDecode.runsTextTolerant(renderer["channelHandle"]),
                photoURL: InnerTubeDecode.thumbnailURLWithScheme(renderer["accountPhoto"]),
                byline: InnerTubeDecode.runsTextTolerant(renderer["accountByline"]),
                isSelected: renderer["isSelected"] as? Bool ?? false,
                authUserIndex: query.first { $0.name == "authuser" }?.value.flatMap(Int.init) ?? 0,
                pageId: pageId.flatMap { $0.isEmpty ? nil : $0 }
            ))
        }
        return channels
    }
}
