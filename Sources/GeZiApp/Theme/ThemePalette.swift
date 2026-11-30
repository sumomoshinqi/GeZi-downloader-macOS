// GeZi for macOS —— 多网盘下载器 (Multi-cloud downloader for macOS)
// Copyright (C) 2026 Yi Yuan (Original GeZi-downloader for Windows)
// Copyright (C) 2026 sumomoshinqi (macOS native port)
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/agpl-3.0>.

import SwiftUI
import AppKit

public enum ThemeMode: String, Codable, CaseIterable, Identifiable {
    case light = "light"
    case dark = "dark"
    case system = "system"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

/// Exact semantic design tokens ported from upstream `Colors.Light.xaml` & `Colors.Dark.xaml`.
public struct GeZiPalette {
    public let appBg: Color
    public let surface: Color
    public let surfaceAlt: Color
    public let surfaceSunken: Color
    public let solidBtnBg: Color
    public let solidBtnFg: Color
    public let primary: Color
    public let primaryLight: Color
    public let primarySoft: Color
    public let success: Color
    public let warning: Color
    public let warningLight: Color
    public let danger: Color
    public let dangerLight: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color
    public let textOnPrimary: Color
    public let border: Color
    public let borderStrong: Color
    public let overlay: Color
    public let avatarTints: [Color]

    public static let light = GeZiPalette(
        appBg: Color(hex: 0xEBEEF5),
        surface: Color(hex: 0xFFFFFF),
        surfaceAlt: Color(hex: 0xF9FAFC),
        surfaceSunken: Color(hex: 0xF1F3F8),
        solidBtnBg: Color(hex: 0x1F2430),
        solidBtnFg: Color(hex: 0xFFFFFF),
        primary: Color(hex: 0x4F6BED),
        primaryLight: Color(hex: 0xEEF1FE),
        primarySoft: Color(hex: 0xDDE3FB),
        success: Color(hex: 0x10B981),
        warning: Color(hex: 0xF59E0B),
        warningLight: Color(hex: 0xFEF3E0),
        danger: Color(hex: 0xEF4444),
        dangerLight: Color(hex: 0xFDECEC),
        textPrimary: Color(hex: 0x1F2430),
        textSecondary: Color(hex: 0x6B7280),
        textTertiary: Color(hex: 0x7B8496),
        textOnPrimary: Color(hex: 0xFFFFFF),
        border: Color(hex: 0xDDE1EA),
        borderStrong: Color(hex: 0xC8CEDC),
        overlay: Color(hex: 0x0F141E).opacity(0.36),
        avatarTints: [
            Color(hex: 0x4F6BED),
            Color(hex: 0x7C5CE0),
            Color(hex: 0x0EA5A5),
            Color(hex: 0xE8845C),
            Color(hex: 0xD9527E),
        ]
    )

    public static let dark = GeZiPalette(
        appBg: Color(hex: 0x1A1D23),
        surface: Color(hex: 0x22262E),
        surfaceAlt: Color(hex: 0x282D36),
        surfaceSunken: Color(hex: 0x15181D),
        solidBtnBg: Color(hex: 0xE8EAF0),
        solidBtnFg: Color(hex: 0x1A1D23),
        primary: Color(hex: 0x5B74F0),
        primaryLight: Color(hex: 0x232A47),
        primarySoft: Color(hex: 0x2C3556),
        success: Color(hex: 0x10B981),
        warning: Color(hex: 0xF59E0B),
        warningLight: Color(hex: 0x33280F),
        danger: Color(hex: 0xEF4444),
        dangerLight: Color(hex: 0x3A1D1F),
        textPrimary: Color(hex: 0xE8EAF0),
        textSecondary: Color(hex: 0xA8B0C0),
        textTertiary: Color(hex: 0x8A93A6),
        textOnPrimary: Color(hex: 0xFFFFFF),
        border: Color(hex: 0x333844),
        borderStrong: Color(hex: 0x454C5C),
        overlay: Color.black.opacity(0.65),
        avatarTints: [
            Color(hex: 0x5B74F0),
            Color(hex: 0x8B6FE8),
            Color(hex: 0x14B8B8),
            Color(hex: 0xEE9070),
            Color(hex: 0xE0698F),
        ]
    )

    public static func `for`(_ scheme: ColorScheme) -> GeZiPalette {
        scheme == .dark ? .dark : .light
    }

    public func capacityColor(ratio: Double) -> Color {
        if ratio >= 0.88 { return danger }
        if ratio >= 0.70 { return warning }
        return success
    }

    public func avatarTint(for name: String) -> Color {
        var h = 0
        for u in name.unicodeScalars { h = h &* 31 &+ Int(u.value) }
        return avatarTints[abs(h) % avatarTints.count]
    }
}

public extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// Reusable card container matching GeZi's crisp 1px border + elevation palette.
public struct GeZiCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let padding: CGFloat
    let content: Content

    public init(padding: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        content
            .padding(padding)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(p.border, lineWidth: 1)
            )
    }
}

/// Theme-safe solid primary button (dark slate in light mode, crisp light in dark mode — matches Motrix/GeZi aesthetic).
public struct GeZiSolidButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let p = GeZiPalette.for(scheme)
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(p.solidBtnFg)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(p.solidBtnBg.opacity(configuration.isPressed ? 0.82 : (isEnabled ? 1.0 : 0.45)))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

public struct GeZiSecondaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let p = GeZiPalette.for(scheme)
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(p.textPrimary.opacity(isEnabled ? 1.0 : 0.45))
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(configuration.isPressed ? p.surfaceSunken : p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(p.borderStrong, lineWidth: 1)
            )
    }
}

/// Loads `app-logo.png` cleanly from `.app` `Bundle.main` resources or SwiftPM `Bundle.module`.
public enum GeZiLogoLoader {
    public static func loadImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "app-logo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let resDir = Bundle.main.resourceURL?.appendingPathComponent("GeZi_GeZiApp.bundle"),
           let b = Bundle(url: resDir),
           let url = b.url(forResource: "app-logo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if !Bundle.main.bundlePath.hasSuffix(".app"),
           let url = Bundle.module.url(forResource: "app-logo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }
}
