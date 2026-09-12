//
//  Logger.swift
//  Hoshi
//
//  Minimal stand-in for LunaNew's Logger.shared.log(...), used throughout the
//  ported module engine — just prints in debug builds instead of writing to
//  LunaNew's on-disk log viewer, which Hoshi has no equivalent screen for.
//

import Foundation

final class Logger {
    static let shared = Logger()

    private init() {}

    func log(_ message: String, type: String = "General") {
        #if DEBUG
        print("[\(type)] \(message)")
        #endif
    }
}
