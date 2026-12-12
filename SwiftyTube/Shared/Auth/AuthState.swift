//
//  AuthState.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Session fields for signed-in requests. Apps own storage; the lib only reads.
public struct AuthState: Sendable, Hashable, Codable {
    public var cookies: [String: String]
    public var sapisid: String?
    public var visitorData: String?
    public var dataSyncId: String?
    /// Position of this account in a multi-login browser profile
    /// (`X-Goog-AuthUser`). Defaults to 0 when nil. Mutating endpoints
    /// reject the request with 401 UNAUTHENTICATED when the index doesn't
    /// match the account the cookies belong to.
    public var authUserIndex: Int?
    /// A brand channel's page id, sent as `X-Goog-PageId` and `onBehalfOfUser`; nil acts as the account's own channel
    public var pageId: String?

    public init(
        cookies: [String: String] = [:],
        sapisid: String? = nil,
        visitorData: String? = nil,
        dataSyncId: String? = nil,
        authUserIndex: Int? = nil,
        pageId: String? = nil
    ) {
        self.cookies = cookies
        self.sapisid = sapisid
        self.visitorData = visitorData
        self.dataSyncId = dataSyncId
        self.authUserIndex = authUserIndex
        self.pageId = pageId
    }

    public static let guest = AuthState()
}
