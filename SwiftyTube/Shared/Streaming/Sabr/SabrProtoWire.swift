//
//  SabrProtoWire.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation

private let maxProtobufFieldNumber: UInt64 = 536_870_911

private func isValidFieldNumber(_ field: UInt64) -> Bool {
    (1 ... maxProtobufFieldNumber).contains(field) && !(19_000 ... 19_999).contains(field)
}

/// Protobuf wire encoder for SABR requests
struct ProtoWriter {
    private(set) var output: [UInt8] = []

    init(capacity: Int = 256) {
        output.reserveCapacity(capacity)
    }

    mutating func int32(_ field: Int, _ value: Int) {
        tag(field, .varint)
        varint(UInt64(bitPattern: Int64(value)))
    }

    mutating func int64(_ field: Int, _ value: Int64) {
        tag(field, .varint)
        varint(UInt64(bitPattern: value))
    }

    mutating func bool(_ field: Int, _ value: Bool) {
        int32(field, value ? 1 : 0)
    }

    mutating func float(_ field: Int, _ value: Float) {
        tag(field, .fixed32)
        let bits = value.bitPattern
        for shift in stride(from: 0, to: 32, by: 8) {
            output.append(UInt8(truncatingIfNeeded: bits >> UInt32(shift)))
        }
    }

    mutating func string(_ field: Int, _ value: String) {
        bytes(field, Array(value.utf8))
    }

    mutating func bytes<C: Collection>(_ field: Int, _ value: C) where C.Element == UInt8 {
        tag(field, .lengthDelimited)
        varint(UInt64(value.count))
        output.append(contentsOf: value)
    }

    /// Always written, even when empty, as innertubex does
    mutating func packedInt32(_ field: Int, _ values: [Int]) {
        var packed = ProtoWriter(capacity: values.count * 2)
        for value in values {
            packed.varint(UInt64(bitPattern: Int64(value)))
        }
        bytes(field, packed.output)
    }

    mutating func message(_ field: Int, _ build: (inout ProtoWriter) -> Void) {
        var child = ProtoWriter()
        build(&child)
        bytes(field, child.output)
    }

    private enum WireType: UInt64 {
        case varint = 0
        case lengthDelimited = 2
        case fixed32 = 5
    }

    private mutating func tag(_ field: Int, _ wireType: WireType) {
        precondition(field > 0 && isValidFieldNumber(UInt64(field)), "Invalid protobuf field number \(field)")
        varint(UInt64(field) << 3 | wireType.rawValue)
    }

    mutating func varint(_ input: UInt64) {
        var value = input
        while value >= 0x80 {
            output.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        output.append(UInt8(value))
    }
}

struct ProtoTag: Equatable {
    let raw: UInt64

    var field: Int { Int(raw >> 3) }
    var wireType: Int { Int(raw & 7) }
}

/// Protobuf wire decoder over `data[from..<to]`
struct ProtoReader {
    private let data: [UInt8]
    private(set) var position: Int
    private let limit: Int

    init(_ data: [UInt8], from: Int = 0, to: Int? = nil) throws {
        let limit = to ?? data.count
        guard from >= 0, from <= limit, limit <= data.count else { throw SabrError("Invalid protobuf input range") }
        self.data = data
        self.position = from
        self.limit = limit
    }

    var hasRemaining: Bool { position < limit }

    mutating func tag() throws -> ProtoTag {
        let raw = try varint()
        guard isValidFieldNumber(raw >> 3) else { throw SabrError("Invalid protobuf field number \(raw >> 3)") }
        return ProtoTag(raw: raw)
    }

    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        for _ in 0 ..< 10 {
            guard position < limit else { throw SabrError("Truncated protobuf varint") }
            let byte = data[position]
            position += 1
            if shift == 63, (byte & 0x7F) > 1 || (byte & 0x80) != 0 {
                throw SabrError("Protobuf varint overflows 64 bits")
            }
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        throw SabrError("Protobuf varint is too long")
    }

    /// A varint that must fit a signed 64-bit value
    mutating func unsigned() throws -> Int64 {
        let value = try varint()
        guard value <= UInt64(Int64.max) else { throw SabrError("Protobuf unsigned value exceeds Int64") }
        return Int64(value)
    }

    mutating func int(min: Int = 0, max: Int = Int(Int32.max)) throws -> Int {
        let value = try unsigned()
        guard value >= Int64(min), value <= Int64(max) else {
            throw SabrError("Protobuf value \(value) is out of range")
        }
        return Int(value)
    }

    mutating func bool() throws -> Bool {
        try unsigned() != 0
    }

    mutating func bytes(maxSize: Int = .max) throws -> [UInt8] {
        let length = try readLength(maxSize: maxSize)
        defer { position += length }
        return Array(data[position ..< position + length])
    }

    mutating func slice(maxSize: Int = .max) throws -> ProtoReader {
        let length = try readLength(maxSize: maxSize)
        defer { position += length }
        return try ProtoReader(data, from: position, to: position + length)
    }

    mutating func string(maxSize: Int = .max) throws -> String {
        let length = try readLength(maxSize: maxSize)
        defer { position += length }
        guard let text = String(bytes: data[position ..< position + length], encoding: .utf8) else {
            throw SabrError("Protobuf string is not UTF-8")
        }
        return text
    }

    mutating func skip(_ tag: ProtoTag) throws {
        switch tag.wireType {
        case 0: _ = try varint()
        case 1: try advance(8)
        case 2: try advance(readLength(maxSize: .max))
        case 5: try advance(4)
        default: throw SabrError("Unsupported protobuf wire type \(tag.wireType)")
        }
    }

    private mutating func readLength(maxSize: Int) throws -> Int {
        let length = try varint()
        guard length <= UInt64(Int32.max) else { throw SabrError("Invalid protobuf length \(length)") }
        guard Int(length) <= maxSize else { throw SabrError("Protobuf field exceeded \(maxSize) bytes") }
        guard position + Int(length) <= limit else { throw SabrError("Truncated protobuf field") }
        return Int(length)
    }

    private mutating func advance(_ count: Int) throws {
        guard count >= 0, position + count <= limit else { throw SabrError("Truncated protobuf field") }
        position += count
    }
}

extension ProtoTag {
    func require(_ wireType: Int) throws {
        guard self.wireType == wireType else {
            throw SabrError("Unexpected protobuf wire type \(self.wireType) for field \(field)")
        }
    }
}
