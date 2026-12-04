//
//  YouTubeSearchFilters.swift
//  SwiftyTube
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation

// Opaque protobuf `params` for `/search`. Each raw value is one filter on its
// own; `YouTubeSearchOptions` combines several into one `params`.

/// Result type filter.
public enum YouTubeSearchFilter: String, Sendable, Hashable, CaseIterable, Codable {
    case video = "EgIQAQ=="
    case channel = "EgIQAg=="
    case playlist = "EgIQAw=="
    case movie = "EgIQBA=="
    case shorts = "EgIQCQ=="

    var fieldValue: Int {
        switch self {
        case .video: 1
        case .channel: 2
        case .playlist: 3
        case .movie: 4
        case .shorts: 9
        }
    }
}

/// Upload-date recency filter.
public enum YouTubeSearchUploadDate: String, Sendable, Hashable, CaseIterable, Codable {
    case lastHour = "EgIIAQ=="
    case today = "EgIIAg=="
    case thisWeek = "EgIIAw=="
    case thisMonth = "EgIIBA=="
    case thisYear = "EgIIBQ=="

    var fieldValue: Int {
        switch self {
        case .lastHour: 1
        case .today: 2
        case .thisWeek: 3
        case .thisMonth: 4
        case .thisYear: 5
        }
    }
}

/// Result duration filter: under 4 minutes, 4–20 minutes, over 20 minutes.
/// YouTube numbers them short = 1, long = 2, medium = 3.
public enum YouTubeSearchDuration: String, Sendable, Hashable, CaseIterable, Codable {
    case short = "EgIYAQ=="
    case medium = "EgIYAw=="
    case long = "EgIYAg=="

    var fieldValue: Int {
        switch self {
        case .short: 1
        case .long: 2
        case .medium: 3
        }
    }
}

/// Result sort order. YouTube now ignores `rating` and `uploadDate` and
/// returns relevance order for them (its own menu offers only Relevance and
/// Popularity); `viewCount` still works.
public enum YouTubeSearchSortOrder: String, Sendable, Hashable, CaseIterable, Codable {
    case relevance = ""
    case uploadDate = "CAI="
    case viewCount = "CAM="
    case rating = "CAE="

    var fieldValue: Int {
        switch self {
        case .relevance: 0
        case .rating: 1
        case .uploadDate: 2
        case .viewCount: 3
        }
    }
}

/// Search filters that combine, encoded as the `/search` `params` protobuf:
/// field 1 is the sort, field 2 holds the filters (1 upload date, 2 type,
/// 3 duration) and field 8 `{1: 1}` searches the query exactly as typed
/// ("Search instead for …").
public struct YouTubeSearchOptions: Sendable, Hashable, Codable {
    public var type: YouTubeSearchFilter?
    public var uploadDate: YouTubeSearchUploadDate?
    public var duration: YouTubeSearchDuration?
    public var sort: YouTubeSearchSortOrder
    /// `false` keeps YouTube from replacing a misspelled query.
    public var correctsSpelling: Bool

    public init(
        type: YouTubeSearchFilter? = nil,
        uploadDate: YouTubeSearchUploadDate? = nil,
        duration: YouTubeSearchDuration? = nil,
        sort: YouTubeSearchSortOrder = .relevance,
        correctsSpelling: Bool = true
    ) {
        self.type = type
        self.uploadDate = uploadDate
        self.duration = duration
        self.sort = sort
        self.correctsSpelling = correctsSpelling
    }

    /// No filter or sort is set (spelling aside).
    public var isDefault: Bool {
        type == nil && uploadDate == nil && duration == nil && sort == .relevance
    }

    /// The base64 `params`, or nil when there's nothing to send.
    public var params: String? {
        var filters: [UInt8] = []
        if let uploadDate { filters += Self.varintField(1, uploadDate.fieldValue) }
        if let type { filters += Self.varintField(2, type.fieldValue) }
        if let duration { filters += Self.varintField(3, duration.fieldValue) }

        var bytes: [UInt8] = []
        if sort != .relevance { bytes += Self.varintField(1, sort.fieldValue) }
        if !filters.isEmpty { bytes += Self.messageField(2, filters) }
        if !correctsSpelling { bytes += Self.messageField(8, Self.varintField(1, 1)) }
        return bytes.isEmpty ? nil : Data(bytes).base64EncodedString()
    }

    private static func varintField(_ number: Int, _ value: Int) -> [UInt8] {
        varint(number << 3) + varint(value)
    }

    private static func messageField(_ number: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(number << 3 | 2) + varint(payload.count) + payload
    }

    private static func varint(_ value: Int) -> [UInt8] {
        var value = UInt64(value)
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            out.append(byte)
        } while value != 0
        return out
    }
}
