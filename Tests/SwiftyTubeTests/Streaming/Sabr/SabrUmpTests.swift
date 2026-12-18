//
//  SabrUmpTests.swift
//  SwiftyTube
//
//  Created by 686udjie on 18/12/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("SABR UMP")
struct SabrUmpTests {
    @Test("UMP varints of every length decode, and a partial one reads as incomplete")
    func varints() throws {
        for value in [0, 1, 127, 128, 16383, 16384, 2_097_151, 2_097_152, 268_435_455, 268_435_456, Int(Int32.max)] {
            let bytes = UmpWriter.varint(value)
            let decoded = try UmpReader.readVarint(bytes, 0, bytes.count)
            #expect(decoded?.value == value)
            #expect(decoded?.next == bytes.count)
            if bytes.count > 1 {
                #expect(try UmpReader.readVarint(bytes, 0, bytes.count - 1) == nil)
            }
        }
        #expect(throws: SabrError.self) { try UmpReader.readVarint([0xF0, 0xFF, 0xFF, 0xFF, 0xFF], 0, 5) }
    }

    @Test("Parts come out whole however the stream is cut, down to one byte at a time")
    func splitChunks() throws {
        let parts = [
            UmpPart(type: 20, data: Array(0 ..< 40)),
            UmpPart(type: 300, data: []),
            UmpPart(type: 21, data: (0 ..< 20000).map { UInt8($0 & 0xFF) }),
            UmpPart(type: 35, data: [1, 2, 3]),
            UmpPart(type: 70000, data: Array(repeating: 7, count: 130))
        ]
        let stream = parts.flatMap { UmpWriter.part($0.type, $0.data) }

        let whole = UmpReader()
        #expect(try whole.feed(stream) == parts)
        try whole.finish()

        for sizes in [[1], [2, 3], [7, 1, 64, 5000], [4096]] {
            let reader = UmpReader()
            var collected: [UmpPart] = []
            for piece in UmpWriter.split(stream, sizes: sizes) {
                collected += try reader.feed(piece)
            }
            try reader.finish()
            #expect(collected == parts, "split by \(sizes)")
        }
    }

    @Test("A streamed part passes through in pieces while the others arrive whole")
    func streamedPart() throws {
        let payload = (0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 * 7) }
        let stream = UmpWriter.part(20, [9]) + UmpWriter.part(21, payload) + UmpWriter.part(22, [9])
        let reader = UmpReader()
        var streamed: [UInt8] = []
        var events: [String] = []
        for piece in UmpWriter.split(stream, sizes: [3, 1, 700]) {
            try reader.feedStreaming(piece, streamPartType: 21, onStream: { event in
                switch event {
                case .start(let type, let size): events.append("start \(type) \(size)")
                case .chunk(let data, let from, let to): streamed += data[from ..< to]
                case .end: events.append("end")
                }
                return true
            }, onPart: { type, _, _, _ in
                events.append("part \(type)")
                return true
            })
        }
        try reader.finish()
        #expect(streamed == payload)
        #expect(events == ["part 20", "start 21 5000", "end", "part 22"])
    }

    @Test("A response cut inside a part fails at the end, and oversized parts are refused")
    func truncationAndLimits() throws {
        let reader = UmpReader()
        _ = try reader.feed(Array(UmpWriter.part(20, [1, 2, 3, 4]).dropLast()))
        #expect(throws: SabrError.self) { try reader.finish() }

        let small = UmpReader(maxPartSize: 10)
        #expect(throws: SabrError.self) { try small.feed(UmpWriter.part(20, Array(repeating: 0, count: 11))) }
    }

    @Test("The processor joins MEDIA parts into the segment its header announced, skipping unselected formats")
    func processorSegments() throws {
        let audio = ProtoWriter.build { header in
            header.int32(1, 1)
            header.int32(3, 251)
            header.int64(6, 500)
            header.int32(9, 3)
            header.int64(11, 10000)
            header.int64(12, 5000)
            header.int64(14, 6)
        }
        let video = ProtoWriter.build { header in
            header.int32(1, 2)
            header.int32(3, 160)
            header.int64(14, 2)
        }
        let stream = UmpWriter.part(20, audio) + UmpWriter.part(20, video)
            + UmpWriter.part(21, [1, 10, 11, 12]) + UmpWriter.part(21, [2, 99, 98]) + UmpWriter.part(21, [1, 13, 14, 15])
            + UmpWriter.part(22, [2]) + UmpWriter.part(22, [1]) + UmpWriter.part(62, [])
        let processor = SabrUmpProcessor(shouldCollectMedia: { $0.formatId.itag == 251 })
        var events: [SabrEvent] = []
        for piece in UmpWriter.split(stream, sizes: [1]) {
            events += try processor.feed(piece)
        }
        try processor.finish()

        let segments = events.compactMap { event -> SabrSegment? in
            if case .segment(let segment) = event { return segment }
            return nil
        }
        #expect(segments.count == 1)
        #expect(segments.first?.data == Data([10, 11, 12, 13, 14, 15]))
        #expect(segments.first?.header.startRange == 500)
        #expect(try segments.first?.endTimeMs() == 15000)
        #expect(events.last == .endOfTrack)
    }

    @Test("A segment longer than its header says, or a MEDIA_END for an unknown header, is an error")
    func processorErrors() throws {
        let header = ProtoWriter.build { header in
            header.int32(1, 1)
            header.int32(3, 251)
            header.int64(14, 2)
        }
        let tooLong = SabrUmpProcessor()
        #expect(throws: SabrError.self) {
            try tooLong.feed(UmpWriter.part(20, header) + UmpWriter.part(21, [1, 1, 2, 3]))
        }
        let unknown = SabrUmpProcessor()
        #expect(throws: SabrError.self) { try unknown.feed(UmpWriter.part(22, [5])) }
        let unfinished = SabrUmpProcessor()
        _ = try unfinished.feed(UmpWriter.part(20, header))
        #expect(throws: SabrError.self) { try unfinished.finish() }
    }

    @Test("After a terminal protection status the processor stops reading")
    func terminalProtection() throws {
        let processor = SabrUmpProcessor()
        let stream = UmpWriter.part(58, ProtoWriter.build { $0.int32(1, 3) }) + UmpWriter.part(62, [])
        let events = try processor.feed(stream)
        #expect(events == [.streamProtectionStatus(status: 3, maxRetries: -1)])
        try processor.finish()
    }
}
