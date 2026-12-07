//
//  CipherCoverageTests.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation
import Testing

@testable import SwiftyTube

@Suite("Cipher coverage")
struct CipherCoverageTests {
    @Test("Fetcher timestamp throws when absent")
    func fetcherTimestampThrows() {
        #expect(throws: CipherError.self) {
            try PlayerJsFetcher.extractSignatureTimestamp(from: "nothing here")
        }
    }

    @Test("BotGuard base64 edge cases")
    func botGuardEdges() {
        #expect(BotGuardService.base64ToU8("!!!") == "new Uint8Array([])")
        #expect(BotGuardService.descramble("!!!") == "!!!")
    }

}
