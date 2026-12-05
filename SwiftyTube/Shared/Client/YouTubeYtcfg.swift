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
    /// the fields the stats endpoints consume. The page makes several
    /// `ytcfg.set` calls; the one with `XSRF_TOKEN` wins, else the first that
    /// parses. Returns nil when the page has no ytcfg block (consent wall,
    /// error page).
    static func fromWatchPageHTML(_ html: String) -> YouTubeYtcfg? {
        var first: YouTubeYtcfg?
        for json in ytcfgJSONObjects(in: html) {
            guard let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            let cfg = from(object)
            if cfg.xsrfToken != nil { return cfg }
            first = first ?? cfg
        }
        return first
    }

    /// Decodes a parsed ytcfg dictionary (also accepts the full
    /// `ytcfg.set({...})` wrapper object).
    static func from(_ object: [String: Any]) -> YouTubeYtcfg {
        func string(_ keys: String...) -> String? {
            for key in keys {
                if let value = object[key] as? String, !value.isEmpty { return value }
                // `PAGE_CL` is a bare number on today's pages.
                if let number = object[key] as? NSNumber { return number.stringValue }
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

    /// The balanced `{...}` argument of the first `ytcfg.set(` call that
    /// takes an object.
    static func ytcfgJSON(in html: String) -> String? {
        ytcfgJSONObjects(in: html).first
    }

    /// The `{...}` arguments of every `ytcfg.set(` call that takes an object,
    /// in page order. Calls like `ytcfg.set('EMERGENCY_BASE_URL', …)`, which
    /// today's watch page makes first, are skipped.
    static func ytcfgJSONObjects(in html: String) -> [String] {
        var objects: [String] = []
        var searchStart = html.startIndex
        while let call = html.range(of: "ytcfg.set(", options: .literal, range: searchStart ..< html.endIndex) {
            searchStart = call.upperBound
            var index = call.upperBound
            while index < html.endIndex, html[index].isWhitespace {
                index = html.index(after: index)
            }
            guard index < html.endIndex, html[index] == "{",
                  let end = balancedObjectEnd(in: html, from: index) else { continue }
            objects.append(String(html[index ..< end]))
            searchStart = end
        }
        return objects
    }

    /// Where the object opening at `start` closes, skipping braces inside
    /// double-quoted strings; nil when it never does.
    private static func balancedObjectEnd(in html: String, from start: String.Index) -> String.Index? {
        var depth = 0
        var inString = false
        var escaped = false
        var cursor = start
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
                    return html.index(after: cursor)
                }
            }
            cursor = html.index(after: cursor)
        }
        return nil
    }
}
