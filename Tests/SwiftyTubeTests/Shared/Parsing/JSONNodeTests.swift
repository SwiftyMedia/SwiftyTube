//
//  JSONNodeTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("JSON node")
struct JSONNodeTests {
    private func node(_ json: String) throws -> JSONNode { try JSONNode(Data(json.utf8)) }

    @Test("values, paths and escapes")
    func values() throws {
        let root = try node(#"{ "a": { "b": ["x", 2, true, null, 1.5, "7"] }, "s": "Q\u00e9\n\"\ud83d\ude00\/", "e": {}, "l": [] }"#)
        let items = Array(try #require(root.at("a", "b")).elements)
        #expect(items.count == 6)
        #expect(items[0].string == "x")
        #expect(items[1].int == 2)
        #expect(items[2].bool == true)
        #expect(items[3].string == nil && items[3].int == nil)
        #expect(items[4].double == 1.5)
        #expect(items[5].intOrText == 7)
        #expect(root["s"]?.string == "Qé\n\"😀/")
        #expect(root["missing"] == nil)
        #expect(root["l"]?.elements.contains { _ in true } == false)
        #expect(root["e"]?.members.isEmpty == true)
    }

    @Test("broken JSON throws", arguments: [
        "", "[1]", "{", #"{"a":1"#, #"{"a":1,}"#, #"{"a" 1}"#, #"{"a":[1,]}"#, #"{"a":"x}"#, #"{"a":1}}"#, #"{"a":1]"#,
        "<html></html>", #"{"a":1} {"b":2}"#, #"{1:2}"#, #"{"a":}"#, #"{"a\"#
    ])
    func broken(_ json: String) {
        #expect(throws: InnerTubeError.self) { try node(json) }
    }

    @Test("first and last elements, also of a missing list")
    func ends() throws {
        let root = try node(#"{"l":[1,2,3],"e":[],"o":{"a":1}}"#)
        #expect(root["l"].elements.first?.int == 1)
        #expect(root["l"].elements.last?.int == 3)
        for key: StaticString in ["e", "o", "missing"] {
            #expect(root[key].elements.first == nil)
            #expect(root[key].elements.last == nil)
        }
    }

    @Test("a dictionary that isn't JSON throws instead of crashing")
    func notJSON() {
        #expect(throws: InnerTubeError.self) { try JSONNode(dictionary: ["date": Date()]) }
    }

    @Test("sweeps keep page order and an array's key")
    func sweep() throws {
        let root = try node(#"{ "z": { "row": { "id": "1", "row": { "id": "2" } } }, "row": [{ "id": "3" }, [{ "id": "4" }]], "a": { "row": 5 } }"#)
        var ids: [String] = []
        root.forEach(["row"]) { row, _ in ids.append(row["id"]?.string ?? "?"); return true }
        #expect(ids == ["1", "2", "3", "4"])
        #expect(root.first("row", where: { $0["id"]?.string == "3" })?["id"]?.string == "3")
        var inner: [String] = []
        root["row"]?.forEach(["row"]) { row, _ in inner.append(row["id"]?.string ?? "?"); return true }
        #expect(inner.isEmpty)
    }

    @Test("text and thumbnails match the old helpers", arguments: [
        #"{"runs":[{"text":"One "},{"text":"two"}]}"#, #"{"runs":[],"simpleText":"Simple"}"#, #"{"text":"Plain"}"#, #"{"simpleText":""}"#,
        #"{"thumbnail":{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"a"},{"url":"b"}]}}}}"#,
        #"{"thumbnail":{"thumbnails":[{"url":"a"},{"url":"b"}]}}"#, #"{"thumbnails":[{"url":"a"}]}"#,
        #"{"croppedSquareThumbnail":{"thumbnails":[{"url":"a"}]}}"#, #"{"thumbnails":[]}"#, "{}"
    ])
    func helpers(_ json: String) throws {
        let new = try node(json)
        let old = try #require(new.dictionary)
        #expect(new.text == InnerTubeDecode.runsTextTolerant(old))
        #expect(new.thumbnailURL == InnerTubeDecode.thumbnailURLTolerant(old))
    }

    @Test("the largest image wins, wherever it is")
    func largestSource() throws {
        let root = try node(#"{"sources":[{"url":"a","width":10,"height":10},{"url":"b","width":90,"height":90},{"url":"c"}],"none":[]}"#)
        #expect(root["sources"]?.largestSourceURL == "b")
        #expect(root["none"]?.largestSourceURL == nil)
    }

    @Test("deep nesting doesn't overflow the stack")
    func deep() throws {
        let depth = 200_000
        let root = try node(#"{"a":"# + String(repeating: "[", count: depth) + String(repeating: "]", count: depth) + "}")
        #expect(!root.contains("b"))
    }
}
