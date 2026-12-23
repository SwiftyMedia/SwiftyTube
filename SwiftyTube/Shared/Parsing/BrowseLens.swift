//
//  BrowseLens.swift
//  SwiftyTube
//
//  Created by 686udjie on 09/10/2026.
//

import Foundation

/// The parts every browse page shares
public enum BrowseLens: Sendable {
    /// The `sectionListRenderer` of the first tab, in one- and two-column layouts
    public static func sectionList(_ page: JSONNode) -> JSONNode? {
        let contents = page["contents"]
        return [contents?["singleColumnBrowseResultsRenderer"], contents?["twoColumnBrowseResultsRenderer"]]
            .compactMap { $0?["tabs"].elements.first?.at("tabRenderer", "content", "sectionListRenderer") }.first
    }

    /// The first tab's sections; nil when the page has no list of them
    public static func browseSections(_ page: JSONNode) -> [JSONNode]? {
        sectionList(page)?["contents"].map { Array($0.elements) }
    }

    public static func firstBrowseSection(_ page: JSONNode) -> JSONNode? {
        browseSections(page)?.first
    }

    /// The sections beside the tab in a two-column page, such as an album's songs
    static func secondarySections(_ page: JSONNode) -> [JSONNode] {
        Array(page.at(
            "contents", "twoColumnBrowseResultsRenderer", "secondaryContents", "sectionListRenderer", "contents"
        ).elements)
    }

    /// The first section, where album, podcast and playlist pages keep their header
    public static func firstSectionItem(_ page: JSONNode) -> JSONNode? {
        let contents = page["contents"]
        let tabs = contents?.at("twoColumnBrowseResultsRenderer", "tabs") ?? contents?.at("singleColumnBrowseResultsRenderer", "tabs")
        return tabs.elements.first?.at("tabRenderer", "content", "sectionListRenderer", "contents").elements.first
    }

    /// The account name's runs in an `account/account_menu` response, which only a working session gets
    public static func accountNameRuns(_ page: JSONNode) -> [JSONNode]? {
        page.at("header", "musicAccountHeaderRenderer", "accountName", "runs").map { Array($0.elements) }
    }

    public static func signedInAccount(_ page: JSONNode) -> SignedInAccount? {
        var account: SignedInAccount?
        page.forEach(["activeAccountHeaderRenderer", "musicAccountHeaderRenderer"]) { header, _ in
            let name = header["accountName"]?.text
            let hasPhoto = header.at("accountPhoto", "thumbnails") != nil
            if hasPhoto || name?.isEmpty == false {
                account = SignedInAccount(name: name, email: header["email"]?.text, hasPhoto: hasPhoto)
            }
            return account == nil
        }
        return account
    }
}

public struct SignedInAccount: Sendable, Equatable {
    public let name: String?
    public let email: String?
    public let hasPhoto: Bool
}
