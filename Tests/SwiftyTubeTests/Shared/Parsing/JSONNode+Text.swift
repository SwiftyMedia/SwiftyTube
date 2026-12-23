//
//  JSONNode+Text.swift
//  SwiftyTubeTests
//
//  Created by 686udjie on 23/12/2026.
//

import Foundation

@testable import SwiftyTube

/// A response written out in a test
func jsonNode(_ json: String) -> JSONNode {
    // swiftlint:disable:next force_try
    try! JSONNode(Data(json.utf8))
}
