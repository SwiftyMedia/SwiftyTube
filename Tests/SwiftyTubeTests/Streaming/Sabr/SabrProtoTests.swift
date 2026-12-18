//
//  SabrProtoTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR protobuf")
struct SabrProtoTests {
    @Test("Varints round-trip, negative int32 takes ten bytes, floats are little-endian fixed32")
    func wirePrimitives() throws {
        let bytes = ProtoWriter.build { writer in
            writer.int64(1, 0)
            writer.int64(2, 300)
            writer.int64(3, Int64.max)
            writer.int32(4, -1)
            writer.float(5, 1)
            writer.bool(6, true)
            writer.string(7, "héllo")
        }
        var reader = try ProtoReader(bytes)
        #expect(try reader.tag() == ProtoTag(raw: 1 << 3))
        #expect(try reader.varint() == 0)
        _ = try reader.tag()
        #expect(try reader.varint() == 300)
        _ = try reader.tag()
        #expect(try reader.unsigned() == Int64.max)
        _ = try reader.tag()
        let before = reader.position
        #expect(try reader.varint() == UInt64.max)
        #expect(reader.position - before == 10)
        let floatTag = try reader.tag()
        #expect(floatTag.field == 5 && floatTag.wireType == 5)
        let floatStart = reader.position
        try reader.skip(floatTag)
        #expect(Array(bytes[floatStart ..< floatStart + 4]) == [0x00, 0x00, 0x80, 0x3F])
        _ = try reader.tag()
        #expect(try reader.bool())
        _ = try reader.tag()
        #expect(try reader.string() == "héllo")
        #expect(!reader.hasRemaining)
    }

    @Test("Truncated, overlong and out-of-range input throws instead of trapping")
    func malformedInput() throws {
        var truncated = try ProtoReader([0x80])
        #expect(throws: SabrError.self) { try truncated.varint() }
        var overlong = try ProtoReader([UInt8](repeating: 0xFF, count: 10) + [0x01])
        #expect(throws: SabrError.self) { try overlong.varint() }
        var shortField = try ProtoReader([0x0A, 0x05, 0x01])
        _ = try shortField.tag()
        #expect(throws: SabrError.self) { try shortField.bytes() }
        var reservedField = try ProtoReader(ProtoWriter.build { $0.varint(UInt64(19_500) << 3) })
        #expect(throws: SabrError.self) { try reservedField.tag() }
        #expect(throws: SabrError.self) { try ProtoReader([1, 2], from: 3) }
    }

    @Test("The request carries client state, the discarded video format, the config and the streamer context")
    func requestEncoding() throws {
        let file = SabrTestFile(container: "webm")
        let bootstrap = try SabrFixture.bootstrap(file: file, host: "rr1---sn-test.googlevideo.com", poToken: "AQID")
        let range = SabrBufferedRange(
            formatId: bootstrap.audioFormatId, startTimeMs: 5000, durationMs: 10000, startSegmentIndex: 2, endSegmentIndex: 3
        )
        let state = SabrProtoCodec.RequestState(
            playerTimeMs: 15000,
            initialized: true,
            bufferedRanges: [range],
            playbackCookie: [7, 7],
            contexts: [
                SabrContext(type: 5, value: [1], sendByDefault: true, writePolicy: 0),
                SabrContext(type: 9, value: [2], sendByDefault: false, writePolicy: 0)
            ],
            activeContextTypes: [5],
            poToken: bootstrap.poToken
        )
        let bytes = SabrProtoCodec.encodeRequest(bootstrap, state)

        var fields: [Int: [[UInt8]]] = [:]
        var reader = try ProtoReader(bytes)
        while reader.hasRemaining {
            let tag = try reader.tag()
            try tag.require(2)
            fields[tag.field, default: []].append(try reader.bytes())
        }
        #expect(fields.keys.sorted() == [1, 2, 3, 5, 16, 17, 19])

        let abr = try Self.varints(fields[1]?.first)
        #expect(abr[21] == 144)
        #expect(abr[28] == 15000)
        #expect(abr[40] == 1)
        #expect(try fields[2]?.map { try Self.varints($0)[1] } == [UInt64(SabrFixture.audioItag), UInt64(SabrFixture.videoItag)])

        // The buffered audio range, then the never-ending range for the video format
        #expect(fields[3]?.count == 2)
        let discard = try Self.varints(fields[3]?.last)
        #expect(discard[3] == UInt64(Int32.max) && discard[4] == UInt64(Int32.max) && discard[5] == UInt64(Int32.max))
        let buffered = try Self.varints(fields[3]?.first)
        #expect(buffered[2] == 5000 && buffered[3] == 10000 && buffered[4] == 2 && buffered[5] == 3)
        #expect(Data(fields[5]?.first ?? []) == bootstrap.ustreamerConfig)
        #expect(try Self.varints(fields[16]?.first)[1] == UInt64(SabrFixture.audioItag))
        #expect(try Self.varints(fields[17]?.first)[1] == UInt64(SabrFixture.videoItag))

        var context = try ProtoReader(fields[19]?.first ?? [])
        var seen: [Int: [UInt8]] = [:]
        var activeContexts = 0
        while context.hasRemaining {
            let tag = try context.tag()
            let payload = try context.bytes()
            switch tag.field {
            case 1:
                #expect(try Self.varints(payload)[16] == 67)
            case 5:
                activeContexts += 1
                #expect(try Self.varints(payload)[1] == 5)
            default:
                seen[tag.field] = payload
            }
        }
        #expect(seen[2] == [1, 2, 3])
        #expect(seen[3] == [7, 7])
        #expect(seen[6] == [9])
        #expect(activeContexts == 1)
    }

    @Test("Media headers read the FormatId message and convert a tick time range to milliseconds")
    func mediaHeader() throws {
        let bytes = ProtoWriter.build { header in
            header.int32(1, 4)
            header.string(2, "dQw4w9WgXcQ")
            header.message(13) { format in
                format.int32(1, 251)
                format.int64(2, 99)
                format.string(3, "x")
            }
            header.int64(6, 1234)
            header.int32(9, 7)
            header.int64(14, 4096)
            header.message(15) { range in
                range.int64(1, 480_000)
                range.int64(2, 240_000)
                range.int32(3, 48000)
            }
        }
        let header = try SabrProtoCodec.decodeMediaHeader(bytes)
        #expect(header.headerId == 4)
        #expect(header.formatId == SabrFormatId(itag: 251, lastModified: 99, xtags: "x"))
        #expect(header.startRange == 1234)
        #expect(header.sequenceNumber == 7)
        #expect(header.contentLength == 4096)
        #expect(header.startMs == 10000)
        #expect(header.durationMs == 5000)
        #expect(!header.isInitSegment)

        let noFormat = ProtoWriter.build { $0.int32(1, 1) }
        #expect(throws: SabrError.self) { try SabrProtoCodec.decodeMediaHeader(noFormat) }
        let wrongWireType = ProtoWriter.build { $0.string(1, "x") }
        #expect(throws: SabrError.self) { try SabrProtoCodec.decodeMediaHeader(wrongWireType) }
    }

    @Test("Control messages: next-request policy, format metadata, redirect, error, protection, contexts")
    func controlMessages() throws {
        let policy = try SabrProtoCodec.decodeNextRequestPolicy(ProtoWriter.build { policy in
            policy.int64(1, 15000)
            policy.int64(3, 30000)
            policy.int64(4, 1500)
            policy.int64(5, 2000)
            policy.bytes(7, [1, 2, 3])
            policy.int32(99, 1)
        })
        #expect(policy == SabrNextRequestPolicy(
            targetAudioReadaheadMs: 15000, maxTimeSinceLastRequestMs: 30000, backoffTimeMs: 1500, minAudioReadaheadMs: 2000, playbackCookie: [1, 2, 3]
        ))

        let initialization = try SabrProtoCodec.decodeFormatInitialization(ProtoWriter.build { meta in
            meta.message(2) { $0.int32(1, 251) }
            meta.int64(3, 40000)
            meta.int32(4, 8)
            meta.int64(9, 1_920_000)
            meta.int32(10, 48000)
        })
        #expect(initialization == SabrFormatInitialization(
            formatId: SabrFormatId(itag: 251), endTimeMs: 40000, endSegmentNumber: 8, durationMs: 40000
        ))
        #expect(try SabrProtoCodec.decodeFormatInitialization(ProtoWriter.build { $0.int64(3, 1) }) == nil)

        #expect(try SabrProtoCodec.decodeRedirect(ProtoWriter.build { $0.string(1, "https://a.googlevideo.com/videoplayback") })
            == "https://a.googlevideo.com/videoplayback")
        let error = try SabrProtoCodec.decodeError(ProtoWriter.build {
            $0.string(1, "sabr.config")
            $0.int32(2, 3)
        })
        #expect(error.type == "sabr.config" && error.code == 3)

        let absent = try SabrProtoCodec.decodeStreamProtectionStatus(ProtoWriter.build { $0.int32(1, 2) })
        #expect(absent.status == 2 && absent.maxRetries == -1)
        let explicit = try SabrProtoCodec.decodeStreamProtectionStatus(ProtoWriter.build {
            $0.int32(1, 2)
            $0.int32(2, 0)
        })
        #expect(explicit.maxRetries == 0)

        let context = try SabrProtoCodec.decodeContextUpdate(ProtoWriter.build {
            $0.int32(1, 5)
            $0.bytes(3, [4, 2])
            $0.bool(4, true)
            $0.int32(5, 2)
        })
        #expect(context == SabrContext(type: 5, value: [4, 2], sendByDefault: true, writePolicy: 2))

        let sending = try SabrProtoCodec.decodeContextSendingPolicy(ProtoWriter.build {
            $0.packedInt32(1, [1, 2])
            $0.int32(2, 3)
            $0.packedInt32(3, [4])
        })
        #expect(sending.start == [1, 2] && sending.stop == [3] && sending.discard == [4])
    }

    @Test("The request number replaces any rn and keeps the rest of the URL")
    func requestNumber() {
        #expect(SabrStreamSession.withRequestNumber("https://a/videoplayback?x=1", 0) == "https://a/videoplayback?x=1&rn=0")
        #expect(SabrStreamSession.withRequestNumber("https://a/videoplayback?rn=4&x=%2F&rn", 5) == "https://a/videoplayback?x=%2F&rn=5")
        #expect(SabrStreamSession.withRequestNumber("https://a/videoplayback", 1) == "https://a/videoplayback?rn=1")
        #expect(SabrStreamSession.withRequestNumber("https://a/videoplayback?y#f", 2) == "https://a/videoplayback?y&rn=2#f")
    }

    // MARK: - Helpers

    /// Varint fields of a message, last value wins
    private static func varints(_ message: [UInt8]?) throws -> [Int: UInt64] {
        var reader = try ProtoReader(message ?? [])
        var values: [Int: UInt64] = [:]
        while reader.hasRemaining {
            let tag = try reader.tag()
            if tag.wireType == 0 { values[tag.field] = try reader.varint() } else { try reader.skip(tag) }
        }
        return values
    }
}
