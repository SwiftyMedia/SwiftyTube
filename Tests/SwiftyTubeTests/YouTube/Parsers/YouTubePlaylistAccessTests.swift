//
//  YouTubePlaylistAccessTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Playlist access")
struct YouTubePlaylistAccessTests {
    // Shaped like a signed-in `VL…` browse: the header's metadata and actions, then the video list
    private func page(editable: Bool, words: [String], toggle: [String: Any]? = nil, description: String? = nil) -> [String: Any] {
        var header: [String: Any] = [
            "metadata": ["contentMetadataViewModel": ["metadataRows": [
                ["metadataParts": [["text": ["content": "by 686udjie"]]]],
                ["metadataParts": words.map { ["text": ["content": $0]] }]
            ]]],
            "actions": ["flexibleActionsViewModel": ["actionsRows": [["actions": toggle.map { [$0] } ?? []]]]]
        ]
        if let description {
            header["description"] = ["descriptionPreviewViewModel": ["description": ["content": description]]]
        }
        let entry: (String, String) -> [String: Any] = { id, set in
            ["playlistVideoRenderer": ["videoId": id, "setVideoId": set, "title": ["runs": [["text": id]]]]]
        }
        var list: [String: Any] = ["contents": [entry("aaaaaaaaaaa", "S1"), entry("bbbbbbbbbbb", "S2")]]
        if editable {
            list["isEditable"] = true
            list["canReorder"] = true
        }
        return [
            "header": ["pageHeaderRenderer": ["content": ["pageHeaderViewModel": header]]],
            "contents": ["twoColumnBrowseResultsRenderer": ["tabs": [["tabRenderer": ["content": [
                "sectionListRenderer": ["contents": [["itemSectionRenderer": ["contents": [
                    ["playlistVideoListRenderer": list]
                ]]]]]
            ]]]]]]
        ]
    }

    private func saveToggle(isToggled: Bool) -> [String: Any] {
        let button: (String, String) -> [String: Any] = { icon, status in
            ["buttonViewModel": ["iconName": icon, "onTap": ["innertubeCommand": [
                "likeEndpoint": ["status": status, "target": ["playlistId": "PL20"]]
            ]]]]
        }
        return ["toggleButtonViewModel": [
            "isToggled": isToggled,
            "defaultButtonViewModel": button("PLAYLIST_ADD", "LIKE"),
            "toggledButtonViewModel": button("PLAYLIST_ADD_CHECK", "INDIFFERENT")
        ]]
    }

    @Test("Your own playlist is editable, with its privacy and description")
    func owned() {
        let access = YouTubeFeedParser.playlistAccess(
            in: .converted(page(editable: true, words: ["Playlist", "Unlisted", "7 videos"], description: "Gym music"))
        )
        #expect(access == YouTubePlaylistAccess(isEditable: true, canReorder: true, privacy: .unlisted, description: "Gym music"))
    }

    @Test("An empty playlist has no list to say it's yours; its Delete does")
    func ownedEmpty() {
        let delete: [String: Any] = ["buttonViewModel": ["onTap": ["innertubeCommand": [
            "confirmDialogEndpoint": ["deletePlaylistEndpoint": ["playlistId": "PL20"]]
        ]]]]
        var json = page(editable: false, words: ["Playlist", "Private", "No videos"], toggle: delete)
        json["contents"] = nil
        #expect(YouTubeFeedParser.playlistAccess(in: .converted(json)) == YouTubePlaylistAccess(isEditable: true, privacy: .private))
    }

    @Test("Someone else's playlist has no privacy, and its Save toggle says whether it's saved")
    func saved() {
        let saved = YouTubeFeedParser.playlistAccess(
            in: .converted(page(editable: false, words: ["Playlist", "28 videos"], toggle: saveToggle(isToggled: true)))
        )
        #expect(!saved.isEditable)
        #expect(saved.privacy == nil)
        #expect(saved.isSaved == true)

        let notSaved = YouTubeFeedParser.playlistAccess(
            in: .converted(page(editable: false, words: ["Public"], toggle: saveToggle(isToggled: false)))
        )
        #expect(notSaved.isSaved == false)
        #expect(notSaved.privacy == nil)
    }

    @Test("Without a Save toggle, saved is unknown")
    func noToggle() {
        #expect(YouTubeFeedParser.playlistAccess(in: .converted(page(editable: true, words: ["Private"]))).isSaved == nil)
        #expect(YouTubeFeedParser.playlistAccess(in: .empty) == YouTubePlaylistAccess())
    }

    @Test("Each entry's setVideoId, by video")
    func entries() {
        #expect(YouTubeFeedParser.setVideoIds(in: .converted(page(editable: true, words: []))) == ["aaaaaaaaaaa": "S1", "bbbbbbbbbbb": "S2"])
    }
}
