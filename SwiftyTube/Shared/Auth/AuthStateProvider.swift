//
//  AuthStateProvider.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Session source for `loadState`. Not `Sendable` (app stores vary).
public protocol AuthStateProvider {
    func cookies() async -> [String: String]
    func sapisid() async -> String?
    func visitorData() async -> String?
    func dataSyncId() async -> String?
    /// The chosen Google account in a multi-login session; nil is the first
    func authUserIndex() async -> Int?
    /// The chosen brand channel; nil is the account's own
    func pageId() async -> String?
}

public extension AuthStateProvider {
    func authUserIndex() async -> Int? { nil }
    func pageId() async -> String? { nil }
}
