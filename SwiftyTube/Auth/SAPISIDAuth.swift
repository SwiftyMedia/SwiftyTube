//
//  SAPISIDAuth.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import CryptoKit
import Foundation

/// SAPISIDHASH auth header.
public enum SAPISIDAuth: Sendable {
    public static func authorizationHeader(sapisid: String, origin: String) -> String {
        let timestamp = Int(Date().timeIntervalSince1970)
        let input = "\(timestamp) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hash)"
    }

    /// Modern triple-token form the web client sends: one hash per SID
    /// cookie family, each bound to the session's user id (`_u` suffix).
    /// `userSessionId` comes from `DATASYNC_ID` in ytcfg.
    public static func authorizationHeader(
        sapisid: String?,
        sapisid1p: String?,
        sapisid3p: String?,
        userSessionId: String,
        origin: String
    ) -> String? {
        let timestamp = Int(Date().timeIntervalSince1970)
        var parts: [String] = []
        for (scheme, sid) in [
            ("SAPISIDHASH", sapisid),
            ("SAPISID1PHASH", sapisid1p),
            ("SAPISID3PHASH", sapisid3p)
        ] {
            guard let sid else { continue }
            let input = "\(userSessionId) \(timestamp) \(sid) \(origin)"
            let digest = Insecure.SHA1.hash(data: Data(input.utf8))
            let hash = digest.map { String(format: "%02x", $0) }.joined()
            parts.append("\(scheme) \(timestamp)_\(hash)_u")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// `DATASYNC_ID` looks like `<id>||` or `page||<id>`; the session user id
    /// is the non-empty side.
    public static func userSessionId(fromDataSyncId dataSyncId: String) -> String? {
        let halves = dataSyncId.components(separatedBy: "||")
        if halves.count == 2 {
            return halves[1].isEmpty ? (halves[0].isEmpty ? nil : halves[0]) : halves[1]
        }
        return dataSyncId.isEmpty ? nil : dataSyncId
    }
}
