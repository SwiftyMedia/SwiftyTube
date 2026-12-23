//
//  YouTubeAccountsParserTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Channel switcher")
struct YouTubeAccountsParserTests {
    private func item(_ name: String, selected: Bool, signin: String, pageId: String? = nil) -> [String: Any] {
        var tokens: [[String: Any]] = [
            ["accountStateToken": ["hasChannel": true]],
            ["accountSigninToken": ["signinUrl": signin]]
        ]
        if let pageId { tokens.append(["pageIdToken": ["pageId": pageId]]) }
        return ["accountItemRenderer": [
            "accountName": ["simpleText": name],
            "channelHandle": ["simpleText": "@\(name.lowercased())"],
            "accountByline": ["simpleText": "12 subscribers"],
            "accountPhoto": ["thumbnails": [["url": "//yt3.ggpht.com/\(name)"]]],
            "isSelected": selected,
            "hasChannel": true,
            "serviceEndpoint": ["selectActiveIdentityEndpoint": ["supportedTokens": tokens]]
        ]]
    }

    @Test("Each channel with its account index and brand page id, the selected one marked")
    func channels() {
        let json: [String: Any] = ["actions": [["updateChannelSwitcherPageAction": ["page": ["channelSwitcherPageRenderer": [
            "header": ["channelSwitcherHeaderRenderer": ["title": ["runs": [["text": "All channels"]]]]],
            "contents": [
                item("Main", selected: true, signin: "/signin?action_handle_signin=true&authuser=0&skip_identity_prompt=true"),
                item("Brand", selected: false, signin: "/signin?action_handle_signin=true&authuser=0&pageid=111222333", pageId: "111222333"),
                item("Other", selected: false, signin: "/signin?action_handle_signin=true&authuser=1&pageid=444")
            ]
        ]]]]]]
        let channels = YouTubeAccountsParser.channels(in: .converted(json))
        #expect(channels.map(\.name) == ["Main", "Brand", "Other"])
        #expect(channels.map(\.isSelected) == [true, false, false])
        #expect(channels.map(\.authUserIndex) == [0, 0, 1])
        #expect(channels.map(\.pageId) == [nil, "111222333", "444"])
        #expect(channels[0].handle == "@main")
        #expect(channels[0].photoURL == "https://yt3.ggpht.com/Main")
    }

    @Test("A brand channel's page id rides on requests, in the header and the context")
    func pageIdOnRequests() async {
        let client = InnerTubeClient(config: .youtube)
        await client.updateAuth(AuthState(cookies: ["SAPISID": "x"], sapisid: "x", pageId: "111222333"))
        let user = await client.contextDict(client: .web, locale: nil)["user"] as? [String: Any]
        #expect(user?["onBehalfOfUser"] as? String == "111222333")
        await client.updateAuth(AuthState(cookies: ["SAPISID": "x"], sapisid: "x"))
        let plain = await client.contextDict(client: .web, locale: nil)["user"] as? [String: Any]
        #expect(plain?["onBehalfOfUser"] == nil)
    }
}
