//
//  YouTubeLocale.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Region + language.
public struct YouTubeLocale: Sendable, Hashable, Codable {
    public let gl: String
    public let hl: String

    /// A region YouTube doesn't serve becomes US: it refuses every request that names one
    public init(gl: String, hl: String) {
        self.gl = Self.servedRegion(gl)
        self.hl = hl
    }

    /// `region` when YouTube serves it, else US
    public static func servedRegion(_ region: String) -> String {
        regions.contains(region.uppercased()) ? region : "US"
    }

    public static let `default` = YouTubeLocale(gl: "US", hl: "en")

    /// The regions YouTube serves
    public static let regions = Set("""
        AE AM AR AT AU AZ BA BD BE BG BH BO BR BY CA CH CL CO CR CY CZ DE DK DO DZ EC EE EG ES
        FI FR GB GE GH GR GT HK HN HR HU ID IE IL IN IQ IS IT JM JO JP KE KH KR KW KZ LA LB LI
        LK LT LU LV LY MA MD ME MK MT MX MY NG NI NL NO NP NZ OM PA PE PG PH PK PL PR PT PY QA
        RO RS RU SA SE SG SI SK SN SV TH TN TR TW TZ UA UG US UY VE VN YE ZA ZW
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
