//
//  SearchSuggestionsTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 17/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Search suggestions")
struct SearchSuggestionsTests {
    @Test("Plain JSON array parses to suggestions")
    func plainArray() {
        let data = Data(#"["cat",[["cats",0],["cat videos",0]]]"#.utf8)
        #expect(SearchSuggestions.parse(data: data) == ["cats", "cat videos"])
    }

    @Test("JSONP wrapper parses")
    func jsonp() {
        let data = Data(#"window.google.ac.h(["cat",[["cats",0],[123,0]]])"#.utf8)
        #expect(SearchSuggestions.parse(data: data) == ["cats"])
    }

    @Test("youtube client entries carry extra channel data; flat lists work too")
    func youtubeClientAndFlatList() {
        let youtube = Data(#"""
        window.google.ac.h(["mrbea",[["mrbeast",0,[512,433],{"zaf":"@MrBeast","zai":"https://yt3.example/a"}],["mrbeast gaming",0,[512,433]]],{"k":1,"q":"x"}])
        """#.utf8)
        #expect(SearchSuggestions.parse(data: youtube) == ["mrbeast", "mrbeast gaming"])

        let flat = Data(#"["mrbea",["mrbeast","mrbeast gaming"],[],{}]"#.utf8)
        #expect(SearchSuggestions.parse(data: flat) == ["mrbeast", "mrbeast gaming"])
    }

    @Test("Malformed payloads yield no suggestions")
    func malformed() {
        #expect(SearchSuggestions.parse(data: Data("not json".utf8)).isEmpty)
        #expect(SearchSuggestions.parse(data: Data(#"["only-query"]"#.utf8)).isEmpty)
    }
}
