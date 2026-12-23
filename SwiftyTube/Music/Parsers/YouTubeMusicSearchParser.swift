//
//  YouTubeMusicSearchParser.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// One row from `music/get_search_suggestions`.
public struct YouTubeMusicSearchSuggestion: Sendable, Hashable {
    /// Display text (may include matched-prefix emphasis runs).
    public var text: String
    /// The `query` the suggestion would search for.
    public var query: String
    /// Optional `params` protobuf from the suggestion's search endpoint
    /// (present when the suggestion is a filtered/direct navigation).
    public var params: String?
    /// Browse id when the suggestion navigates to an entity page.
    public var browseId: String?

    public init(text: String, query: String, params: String? = nil, browseId: String? = nil) {
        self.text = text
        self.query = query
        self.params = params
        self.browseId = browseId
    }
}

/// Parses `music/get_search_suggestions` responses.
public enum YouTubeMusicSearchParser: Sendable {
    /// Suggestion rows in response order.
    public static func suggestions(in page: JSONNode) -> [YouTubeMusicSearchSuggestion] {
        var suggestions: [YouTubeMusicSearchSuggestion] = []
        page.forEach(["searchSuggestionRenderer"]) { row, _ in
            guard let text = row["suggestion"]?.text else { return true }
            let endpoint = row.at("navigationEndpoint", "searchEndpoint")
            suggestions.append(YouTubeMusicSearchSuggestion(
                text: text,
                query: endpoint?["query"]?.string ?? text,
                params: endpoint?["params"]?.string,
                browseId: endpoint?["browseId"]?.string
            ))
            return true
        }
        return suggestions
    }
}
