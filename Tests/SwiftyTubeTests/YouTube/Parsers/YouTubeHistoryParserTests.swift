//
//  YouTubeHistoryParserTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 30/11/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("YouTube history parser")
struct YouTubeHistoryParserTests {
    /// The lockup's overflow sheet nests deeply; build it as literals.
    /// `lockupMetadataViewModel` needs a `title` for the video parse and a
    /// `menuButton` for the remove token.
    private static func lockup(
        videoId: String,
        title: String = "Watched video",
        removeToken: String? = nil,
        removeTitle: String = "Remove from watch history"
    ) -> [String: Any] {
        var menuItems: [[String: Any]] = [
            ["listItemViewModel": ["title": ["content": "Save to Watch later"]]]
        ]
        if let removeToken {
            menuItems.append([
                "listItemViewModel": [
                    "title": ["content": removeTitle],
                    "rendererContext": ["commandContext": ["onTap": ["innertubeCommand": [
                        "feedbackEndpoint": ["feedbackToken": removeToken]
                    ]]]]
                ]
            ])
        }
        let sheet = ["sheetViewModel": ["content": ["listViewModel": ["listItems": menuItems]]]]
        let inline = ["inlineContent": sheet]
        let strategy = ["panelLoadingStrategy": inline]
        let command = ["showSheetCommand": strategy]
        let tap = ["onTap": ["innertubeCommand": command]]
        let button = ["buttonViewModel": tap]
        return [
            "contentId": videoId,
            "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "metadata": ["lockupMetadataViewModel": [
                "title": ["content": title],
                "menuButton": button
            ]]
        ]
    }

    @Test("page pairs videos with their remove tokens")
    func pairsTokens() {
        let json: [String: Any] = ["contents": ["items": [
            ["lockupViewModel": Self.lockup(videoId: "abc123", removeToken: "TOK_remove_abc")]
        ]]]
        let page = YouTubeHistoryParser.page(in: .converted(json))
        #expect(page.items.count == 1)
        #expect(page.items.first?.video.videoId == "abc123")
        #expect(page.items.first?.video.title == "Watched video")
        #expect(page.items.first?.removeToken == "TOK_remove_abc")
    }

    @Test("rows without the sheet get a nil token")
    func missingToken() {
        let json: [String: Any] = [
            "lockupViewModel": Self.lockup(videoId: "solo", title: "Solo")
        ]
        let page = YouTubeHistoryParser.page(in: .converted(json))
        #expect(page.items.first?.video.videoId == "solo")
        #expect(page.items.first?.removeToken == nil)
    }

    @Test("the token is found in other languages")
    func translatedMenu() {
        let json: [String: Any] = [
            "lockupViewModel": Self.lockup(videoId: "v1", removeToken: "TOK", removeTitle: "从观看记录中移除")
        ]
        #expect(YouTubeHistoryParser.page(in: .converted(json)).items.first?.removeToken == "TOK")
    }

    @Test("continuation is lifted for pagination")
    func continuation() {
        let json: [String: Any] = [
            "lockupViewModel": Self.lockup(videoId: "v1", title: "T"),
            "continuationContents": ["continuationItemRenderer": [
                "continuationEndpoint": ["continuationCommand": ["token": "CONT_token"]]
            ]]
        ]
        #expect(YouTubeHistoryParser.page(in: .converted(json)).continuation == "CONT_token")
    }
}
