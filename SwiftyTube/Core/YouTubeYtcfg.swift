//
//  YouTubeYtcfg.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation

/// Tokens scraped from a watch page's `ytcfg.set({...})` bootstrap. The
/// `api/stats/watchtime` beacon needs several of these as `x-youtube-*`
/// headers; `session_token` in the form body is `xsrfToken`.
public struct YouTubeYtcfg: Sendable, Hashable {
    public var xsrfToken: String?
    public var identityToken: String?
    public var dataSyncId: String?
    public var pageBuildLabel: String?
    public var pageCL: String?
    public var visitorData: String?
    public var timeZone: String?
    public var utcOffsetMinutes: Int?

    public init(
        xsrfToken: String? = nil,
        identityToken: String? = nil,
        dataSyncId: String? = nil,
        pageBuildLabel: String? = nil,
        pageCL: String? = nil,
        visitorData: String? = nil,
        timeZone: String? = nil,
        utcOffsetMinutes: Int? = nil
    ) {
        self.xsrfToken = xsrfToken
        self.identityToken = identityToken
        self.dataSyncId = dataSyncId
        self.pageBuildLabel = pageBuildLabel
        self.pageCL = pageCL
        self.visitorData = visitorData
        self.timeZone = timeZone
        self.utcOffsetMinutes = utcOffsetMinutes
    }
}

public extension YouTubeYtcfg {
    /// Pulls the `ytcfg.set({...})` object out of watch-page HTML and decodes
    /// the fields the stats endpoints consume. Returns nil when the page has
    /// no ytcfg block (consent wall, error page).
    static func fromWatchPageHTML(_ html: String) -> YouTubeYtcfg? {
        guard let json = ytcfgJSON(in: html),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return from(object)
    }

    /// Decodes a parsed ytcfg dictionary (also accepts the full
    /// `ytcfg.set({...})` wrapper object).
    static func from(_ object: [String: Any]) -> YouTubeYtcfg {
        func string(_ keys: String...) -> String? {
            for key in keys {
                if let value = object[key] as? String, !value.isEmpty { return value }
            }
            return nil
        }
        let offset = (object["UTC_OFFSET_MINUTES"] as? NSNumber)?.intValue
            ?? (object["UTC_OFFSET_MINUTES"] as? String).flatMap(Int.init)
        return YouTubeYtcfg(
            xsrfToken: string("XSRF_TOKEN"),
            identityToken: string("ID_TOKEN"),
            dataSyncId: string("DATASYNC_ID"),
            pageBuildLabel: string("PAGE_BUILD_LABEL"),
            pageCL: string("PAGE_CL"),
            visitorData: string("VISITOR_DATA"),
            timeZone: string("TIME_ZONE"),
            utcOffsetMinutes: offset
        )
    }

    /// Extracts the balanced `{...}` argument of the first `ytcfg.set(` call.
    static func ytcfgJSON(in html: String) -> String? {
        guard let range = html.range(of: "ytcfg.set(") else { return nil }
        var index = range.upperBound
        // Skip whitespace and an optional opening paren.
        while index < html.endIndex, html[index] == " " || html[index] == "\n" || html[index] == "\t" {
            index = html.index(after: index)
        }
        guard index < html.endIndex, html[index] == "{" else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var end = html.endIndex
        var cursor = index
        while cursor < html.endIndex {
            let ch = html[cursor]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    end = html.index(after: cursor)
                    break
                }
            }
            cursor = html.index(after: cursor)
        }
        guard depth == 0, end > index else { return nil }
        return String(html[index ..< end])
    }
}
