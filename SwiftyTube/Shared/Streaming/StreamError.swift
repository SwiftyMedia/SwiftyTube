//
//  StreamError.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Stream resolution errors.
public enum StreamError: Error, LocalizedError, Sendable {
    case unplayable(reason: String)
    case noStreams
    case noSuitableFormat
    case noStreamUrl
    case validationFailed(String)
    case allClientsFailed

    /// Whether asking again in a few seconds may work: not for a private or removed video, or a rate limit, which lasts longer
    public var isTemporary: Bool {
        guard case .unplayable(let reason) = self else { return true }
        switch UnplayableKind(reason: reason) {
        case .stalePage, .botCheck: return true
        case .rateLimited, .clientRetired, .other: return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unplayable(let reason):
            return "Not playable: \(reason)"
        case .noStreams:
            return "No streaming data in response"
        case .noSuitableFormat:
            return "No suitable format found"
        case .noStreamUrl:
            return "Format has no direct stream URL and no cipher data"
        case .validationFailed(let client):
            return "\(client) stream URL failed Range validation"
        case .allClientsFailed:
            return "All clients failed to resolve a valid stream URL"
        }
    }
}
