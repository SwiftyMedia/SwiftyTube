//
//  JSONNode+InnerTube.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

/// YouTube's own shapes, read in one place
public extension JSONNode {
    /// Runs, simpleText, text or a bare string
    var text: String? {
        if let string { return string }
        var joined = ""
        for run in self["runs"].elements { joined += run["text"]?.string ?? "" }
        if !joined.isEmpty { return joined }
        if let simple = self["simpleText"]?.string, !simple.isEmpty { return simple }
        if let text = self["text"]?.string, !text.isEmpty { return text }
        return nil
    }

    /// The last, largest image in any envelope YouTube uses
    var thumbnailURL: String? {
        let lists = [
            at("thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails"), at("thumbnail", "thumbnails"),
            self["thumbnails"], at("croppedSquareThumbnail", "thumbnails")
        ]
        for list in lists { if let url = list.elements.last?["url"]?.string { return url } }
        return nil
    }

    /// `thumbnailURL`, with "https:" on links that start with "//"
    var thumbnailURLWithScheme: String? {
        thumbnailURL.map { $0.hasPrefix("//") ? "https:" + $0 : $0 }
    }

    /// The biggest of `sources` by width times height
    var largestSourceURL: String? {
        var best: JSONNode?, bestArea = -1
        for source in elements {
            let area = (source["width"]?.int ?? 0) * (source["height"]?.int ?? 0)
            if area > bestArea { best = source; bestArea = area }
        }
        return best?["url"]?.string
    }

    /// The page a row, card or run opens: its `navigationEndpoint.browseEndpoint.browseId`
    var browseId: String? { at("navigationEndpoint", "browseEndpoint", "browseId")?.string }

    /// The text of one of a YouTube Music row's `flexColumns`: the title first, then the byline and album
    func flexColumn(_ index: Int) -> JSONNode? {
        for (position, column) in self["flexColumns"].elements.enumerated() where position == index {
            let row = column["musicResponsiveListItemFlexColumnRenderer"] ?? column["musicResponsiveListItemColumnRenderer"]
            return row?["text"]
        }
        return nil
    }

    /// The next-page token in a list's `continuations`
    var nextContinuation: String? {
        self["continuations"].elements.first?.at("nextContinuationData", "continuation")?.string
    }
}
