//
//  JSONNode.swift
//  SwiftyTube
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

// Text with a broken character still shows, so nothing here returns nil for one
// swiftlint:disable optional_data_string_conversion

/// One response's bytes and a flat list of where each key and value sits in them
final class JSONIndex: Sendable {
    enum Kind: UInt8, Sendable { case object, array, key, string, literal }

    struct Entry: Sendable {
        var start: UInt32
        var end: UInt32
        /// The entry after this one and everything inside it
        var next: UInt32
        /// The key this value sits under; array elements share their array's key
        var key: UInt32
        var kind: Kind
        var hasEscapes: Bool
    }

    static let noKey = UInt32.max
    let bytes: [UInt8]
    let entries: [Entry]

    init(_ data: Data) throws {
        guard data.count < Int(UInt32.max) else { throw InnerTubeError.decodingFailed }
        let bytes = [UInt8](data)
        self.bytes = bytes
        self.entries = try bytes.withUnsafeBufferPointer(Self.scan)
    }

    /// `{}`
    private init() {
        bytes = Array("{}".utf8)
        entries = [Entry(start: 0, end: 2, next: 1, key: Self.noKey, kind: .object, hasEscapes: false)]
    }

    static let empty = JSONIndex()

    private static func scan(_ bytes: UnsafeBufferPointer<UInt8>) throws -> [Entry] {
        enum Expect { case value, valueOrEnd, key, keyOrEnd, colon, commaOrEnd, nothing }
        var entries: [Entry] = []
        entries.reserveCapacity(bytes.count / 24)
        var open: [Int] = []
        var expect = Expect.value
        var key = noKey
        var i = 0
        let count = bytes.count

        while i < count {
            let byte = bytes[i]
            if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { i += 1; continue }
            switch byte {
            case UInt8(ascii: "\""):
                let isKey = expect == .key || expect == .keyOrEnd
                guard isKey || expect == .value || expect == .valueOrEnd else { throw InnerTubeError.decodingFailed }
                i += 1
                let start = i
                var hasEscapes = false
                while i < count, bytes[i] != UInt8(ascii: "\"") {
                    if bytes[i] == UInt8(ascii: "\\") { hasEscapes = true; i += 1 }
                    i += 1
                }
                guard i < count else { throw InnerTubeError.decodingFailed }
                if isKey { key = UInt32(entries.count) }
                entries.append(Entry(
                    start: UInt32(start), end: UInt32(i), next: UInt32(entries.count + 1),
                    key: isKey ? noKey : key, kind: isKey ? .key : .string, hasEscapes: hasEscapes
                ))
                i += 1
                expect = isKey ? .colon : open.isEmpty ? .nothing : .commaOrEnd
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                guard expect == .value || expect == .valueOrEnd else { throw InnerTubeError.decodingFailed }
                let isObject = byte == UInt8(ascii: "{")
                open.append(entries.count)
                entries.append(Entry(
                    start: UInt32(i), end: 0, next: 0, key: key, kind: isObject ? .object : .array, hasEscapes: false
                ))
                i += 1
                expect = isObject ? .keyOrEnd : .valueOrEnd
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard let opened = open.popLast(),
                      (entries[opened].kind == .object) == (byte == UInt8(ascii: "}")),
                      expect == .commaOrEnd || expect == .keyOrEnd || expect == .valueOrEnd else {
                    throw InnerTubeError.decodingFailed
                }
                i += 1
                entries[opened].end = UInt32(i)
                entries[opened].next = UInt32(entries.count)
                key = open.last.map { entries[$0].key } ?? noKey
                expect = open.isEmpty ? .nothing : .commaOrEnd
            case UInt8(ascii: ","):
                guard expect == .commaOrEnd, let current = open.last else { throw InnerTubeError.decodingFailed }
                i += 1
                expect = entries[current].kind == .object ? .key : .value
            case UInt8(ascii: ":"):
                guard expect == .colon else { throw InnerTubeError.decodingFailed }
                i += 1
                expect = .value
            default:
                guard expect == .value || expect == .valueOrEnd else { throw InnerTubeError.decodingFailed }
                let start = i
                while i < count, isLiteral(bytes[i]) { i += 1 }
                guard i > start else { throw InnerTubeError.decodingFailed }
                entries.append(Entry(
                    start: UInt32(start), end: UInt32(i), next: UInt32(entries.count + 1),
                    key: key, kind: .literal, hasEscapes: false
                ))
                expect = open.isEmpty ? .nothing : .commaOrEnd
            }
        }
        guard expect == .nothing else { throw InnerTubeError.decodingFailed }
        return entries
    }

    /// The characters of a number, true, false or null
    private static func isLiteral(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "E"), UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "."): true
        default: false
        }
    }

    func matches(_ entry: Int, _ name: StaticString) -> Bool {
        let found = entries[entry]
        let length = name.utf8CodeUnitCount
        guard Int(found.end - found.start) == length else { return false }
        return bytes.withUnsafeBufferPointer {
            memcmp($0.baseAddress! + Int(found.start), name.utf8Start, length) == 0
        }
    }

    func text(_ entry: Int) -> String {
        let found = entries[entry]
        let slice = bytes[Int(found.start)..<Int(found.end)]
        return found.hasEscapes ? Self.unescaped(slice) : String(decoding: slice, as: UTF8.self)
    }

    private static func unescaped(_ slice: ArraySlice<UInt8>) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(slice.count)
        var i = slice.startIndex
        func hex(at start: Int) -> UInt32? {
            guard start + 4 <= slice.endIndex else { return nil }
            return UInt32(String(decoding: slice[start..<start + 4], as: UTF8.self), radix: 16)
        }
        while i < slice.endIndex {
            guard slice[i] == UInt8(ascii: "\\"), i + 1 < slice.endIndex else { out.append(slice[i]); i += 1; continue }
            let escape = slice[i + 1]
            i += 2
            switch escape {
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "u"):
                guard var code = hex(at: i) else { continue }
                i += 4
                // Emoji arrive as two halves
                if (0xD800..<0xDC00).contains(code), i + 1 < slice.endIndex, slice[i] == UInt8(ascii: "\\"),
                   slice[i + 1] == UInt8(ascii: "u"), let low = hex(at: i + 2), (0xDC00..<0xE000).contains(low) {
                    code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                    i += 6
                }
                out.append(contentsOf: String(Unicode.Scalar(code) ?? "\u{FFFD}").utf8)
            default: out.append(escape)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// One value in a response. Copying it is cheap, and it's safe to pass between threads
public struct JSONNode: Sendable {
    let index: JSONIndex
    let position: Int

    private init(_ index: JSONIndex, _ position: Int) {
        self.index = index
        self.position = position
    }

    /// - Throws: `InnerTubeError.decodingFailed` unless `data` is one complete JSON object
    public init(_ data: Data) throws {
        let index = try JSONIndex(data)
        guard index.entries.first?.kind == .object else { throw InnerTubeError.decodingFailed }
        self.init(index, 0)
    }

    /// For tests and code that still has a dictionary; slow, so never for a response
    public init(dictionary: [String: Any]) throws {
        // Foundation crashes on anything else
        guard JSONSerialization.isValidJSONObject(dictionary) else { throw InnerTubeError.decodingFailed }
        try self.init(JSONSerialization.data(withJSONObject: dictionary))
    }

    /// An object with nothing in it
    static let empty = JSONNode(.empty, 0)

    private var entry: JSONIndex.Entry { index.entries[position] }

    // MARK: - Lookups

    public subscript(_ key: StaticString) -> JSONNode? {
        guard entry.kind == .object else { return nil }
        var child = position + 1
        let end = Int(entry.next)
        while child < end {
            if index.matches(child, key) { return JSONNode(index, child + 1) }
            child = Int(index.entries[child + 1].next)
        }
        return nil
    }

    public func at(_ path: StaticString...) -> JSONNode? {
        var node = self
        for key in path {
            guard let next = node[key] else { return nil }
            node = next
        }
        return node
    }

    // MARK: - Values

    public var isObject: Bool { entry.kind == .object }
    public var isArray: Bool { entry.kind == .array }
    public var string: String? { entry.kind == .string ? index.text(position) : nil }
    public var int: Int? { literal.flatMap { Int($0) } }
    public var double: Double? { literal.flatMap { Double($0) } }
    public var bool: Bool? { literal.flatMap { Bool($0) } }
    /// Counts and lengths arrive as either `"12"` or `12`
    public var intOrText: Int? { int ?? string.flatMap { Int($0) } }
    private var literal: String? { entry.kind == .literal ? index.text(position) : nil }

    // MARK: - Children

    /// Array elements; empty for anything else
    public var elements: Elements { Elements(node: self) }

    public struct Elements: Sequence, IteratorProtocol {
        private let index: JSONIndex?
        private var child = 0
        private var end = 0

        fileprivate init(node: JSONNode?) {
            index = node?.index
            guard let node, node.isArray else { return }
            child = node.position + 1
            end = Int(node.entry.next)
        }

        public mutating func next() -> JSONNode? {
            guard let index, child < end else { return nil }
            defer { child = Int(index.entries[child].next) }
            return JSONNode(index, child)
        }

        public var first: JSONNode? { first { _ in true } }
        public var last: JSONNode? { reduce(nil) { $1 } }
    }

    /// An object's keys and values, in the order YouTube sent them
    public var members: [(key: String, value: JSONNode)] {
        guard isObject else { return [] }
        var out: [(String, JSONNode)] = []
        var child = position + 1
        while child < Int(entry.next) {
            out.append((index.text(child), JSONNode(index, child + 1)))
            child = Int(index.entries[child + 1].next)
        }
        return out
    }

    // MARK: - Sweeps

    /// Every object under one of `names`, at any depth, in document order. Return false to stop
    public func forEach(_ names: [StaticString], _ visit: (_ node: JSONNode, _ name: Int) -> Bool) {
        var child = position + 1
        let end = Int(entry.next)
        while child < end {
            let found = index.entries[child]
            if found.kind == .object, found.key != JSONIndex.noKey, Int(found.key) > position,
               let name = names.firstIndex(where: { index.matches(Int(found.key), $0) }),
               !visit(JSONNode(index, child), name) { return }
            child += 1
        }
    }

    public func first(_ names: StaticString..., where matches: (JSONNode) -> Bool = { _ in true }) -> JSONNode? {
        var result: JSONNode?
        forEach(names) { node, _ in
            guard matches(node) else { return true }
            result = node
            return false
        }
        return result
    }

    public func contains(_ names: StaticString..., where matches: (JSONNode) -> Bool = { _ in true }) -> Bool {
        var found = false
        forEach(names) { node, _ in
            found = matches(node)
            return !found
        }
        return found
    }

    /// The first text under `name`, at any depth; `forEach` only finds objects
    public func firstString(_ name: StaticString) -> String? {
        var child = position + 1
        let end = Int(entry.next)
        while child < end {
            let found = index.entries[child]
            if found.kind == .string, found.key != JSONIndex.noKey, Int(found.key) > position,
               index.matches(Int(found.key), name) { return index.text(child) }
            child += 1
        }
        return nil
    }

    // MARK: - Old code

    /// For code that still reads dictionaries, and for JSON sent back to YouTube
    public var dictionary: [String: Any]? {
        guard isObject else { return nil }
        let slice = Data(index.bytes[Int(entry.start)..<Int(entry.end)])
        return (try? JSONSerialization.jsonObject(with: slice)) as? [String: Any]
    }
}

public extension JSONNode? {
    /// So a missing list loops zero times: `for row in page["rows"].elements`
    var elements: JSONNode.Elements { JSONNode.Elements(node: self) }
}
// swiftlint:enable optional_data_string_conversion
