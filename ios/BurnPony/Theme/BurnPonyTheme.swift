//
//  BurnPonyTheme.swift
//  BurnPony
//
//  Design tokens derived from the app icon. These are the single source of
//  truth for the ember palette; the viewer page and crypto test page carry
//  the same hex values in their CSS variables.
//
//  background #050408, panel #14121A, line #262331, ink #FFF0DD,
//  dim #AFA294, ember #F67529, emberDeep #EB2F33, buttonInk #1A0E08
//

import SwiftUI

enum BurnPonyTheme {

    static let background = Color(hexValue: 0x050408)
    static let panel = Color(hexValue: 0x14121A)
    static let line = Color(hexValue: 0x262331)
    static let ink = Color(hexValue: 0xFFF0DD)
    static let dim = Color(hexValue: 0xAFA294)
    static let ember = Color(hexValue: 0xF67529)
    static let emberDeep = Color(hexValue: 0xEB2F33)
    static let danger = Color(hexValue: 0xEB2F33)
    // Green for the living: Active notes read as alive, not as brand accent
    // (tester feedback, build 2). App-only; the viewer has no Active state.
    static let active = Color(hexValue: 0x4CC38A)
    static let buttonInk = Color(hexValue: 0x1A0E08)
    static let fieldBackground = Color(hexValue: 0x0B0A10)

    static let emberGradient = LinearGradient(
        colors: [ember, emberDeep],
        startPoint: .top,
        endPoint: .bottom
    )
}

extension Color {
    init(hexValue: UInt32) {
        self.init(
            red: Double((hexValue >> 16) & 0xFF) / 255.0,
            green: Double((hexValue >> 8) & 0xFF) / 255.0,
            blue: Double(hexValue & 0xFF) / 255.0
        )
    }
}
