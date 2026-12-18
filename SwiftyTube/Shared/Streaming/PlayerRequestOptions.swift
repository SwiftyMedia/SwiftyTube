//
//  PlayerRequestOptions.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Playback-specific request knobs for `/player` calls.
public struct PlayerRequestOptions: Sendable, Hashable {
    /// Player.js signature timestamp, required by web clients.
    public var signatureTimestamp: Int?
    /// PoToken for web clients (`serviceIntegrityDimensions`).
    public var poToken: String?
    /// A TV sign-in access token; the request then carries it instead of the cookies
    public var tvAccessToken: String?

    public init(signatureTimestamp: Int? = nil, poToken: String? = nil, tvAccessToken: String? = nil) {
        self.signatureTimestamp = signatureTimestamp
        self.poToken = poToken
        self.tvAccessToken = tvAccessToken
    }

    public static let `default` = PlayerRequestOptions()
}
