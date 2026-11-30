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
import GeZiCore

/// Multi-segment lane strip visualization showing chunk completion across the entire file.
public struct LaneStripView: View {
    @Environment(\.colorScheme) private var scheme
    public let lanes: [Double]
    public let isCompleted: Bool

    public init(lanes: [Double], isCompleted: Bool) {
        self.lanes = lanes
        self.isCompleted = isCompleted
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        let bars = lanes.isEmpty ? Array(repeating: isCompleted ? 1.0 : 0.0, count: 24) : lanes
        HStack(spacing: 2) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, ratio in
                let clamped = min(1.0, max(0.0, ratio))
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(
                        clamped >= 0.99
                            ? (isCompleted ? p.success : p.primary)
                            : (clamped > 0.02 ? p.primary.opacity(0.35 + clamped * 0.55) : p.surfaceSunken)
                    )
                    .frame(height: 6)
            }
        }
    }
}

/// Three-stop Speed Tier segmented slider (Standard 512 / Boost 1024 / Overload 3000).
public struct SpeedTierSlider: View {
    @Environment(\.colorScheme) private var scheme
    @Binding public var tier: SpeedTier

    public init(tier: Binding<SpeedTier>) {
        self._tier = tier
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        HStack(spacing: 3) {
            ForEach(SpeedTier.allCases) { item in
                let selected = (tier == item)
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                        tier = item
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(dotColor(for: item, palette: p))
                            .frame(width: 6, height: 6)
                        Text(item.name)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    }
                    .foregroundColor(selected ? p.textPrimary : p.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(selected ? p.surface : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: selected ? Color.black.opacity(0.08) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(p.surfaceSunken)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(p.border, lineWidth: 1))
    }

    private func dotColor(for item: SpeedTier, palette p: GeZiPalette) -> Color {
        switch item {
        case .standard: return p.textSecondary
        case .boost: return p.warning
        case .overload: return p.danger
        }
    }
}

/// Floating Dynamic Island notification pill.
public struct ToastIslandView: View {
    @Environment(\.colorScheme) private var scheme
    public let toast: ToastMessage

    public init(toast: ToastMessage) {
        self.toast = toast
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(accent(p))
            Text(toast.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(p.textPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(p.surface.opacity(0.97))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(p.borderStrong, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 4)
    }

    private var iconName: String {
        switch toast.level {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func accent(_ p: GeZiPalette) -> Color {
        switch toast.level {
        case .info: return p.primary
        case .success: return p.success
        case .warning: return p.warning
        case .error: return p.danger
        }
    }
}

/// Circular user avatar with graceful fallback to hashed colored initial badge.
public struct AvatarBadgeView: View {
    @Environment(\.colorScheme) private var scheme
    public let name: String
    public let avatarUrl: String
    public let size: CGFloat

    public init(name: String, avatarUrl: String, size: CGFloat = 38) {
        self.name = name
        self.avatarUrl = avatarUrl
        self.size = size
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        let initial = name.first.map(String.init) ?? "?"
        Group {
            if let url = URL(string: avatarUrl), !avatarUrl.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        fallbackCircle(p: p, initial: initial)
                    }
                }
            } else {
                fallbackCircle(p: p, initial: initial)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private func fallbackCircle(p: GeZiPalette, initial: String) -> some View {
        ZStack {
            Circle().fill(name.isEmpty ? p.surfaceSunken : p.avatarTint(for: name))
            Text(initial)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundColor(name.isEmpty ? p.textTertiary : .white)
        }
    }
}

/// Semantic SF Symbol icon by file extension.
public struct FileTypeIconView: View {
    @Environment(\.colorScheme) private var scheme
    public let name: String
    public let isDir: Bool

    public init(name: String, isDir: Bool) {
        self.name = name
        self.isDir = isDir
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        let (symbol, color) = resolve(p)
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundColor(color)
            .frame(width: 22)
    }

    private func resolve(_ p: GeZiPalette) -> (String, Color) {
        if isDir { return ("folder.fill", p.warning) }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "mkv", "mov", "avi", "flv", "webm", "m4v", "ts":
            return ("film", p.primary)
        case "mp3", "flac", "wav", "aac", "m4a", "ogg":
            return ("music.note", Color(hex: 0x7C5CE0))
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "bmp", "svg":
            return ("photo", p.success)
        case "zip", "rar", "7z", "tar", "gz", "xz", "dmg", "iso":
            return ("archivebox", Color(hex: 0xE8845C))
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md":
            return ("doc.text", p.textSecondary)
        case "apk", "ipa", "pkg", "app", "exe":
            return ("shippingbox", p.primary)
        default:
            return ("doc", p.textTertiary)
        }
    }
}

/// Compact pan badge pill.
public struct PanBadgeView: View {
    @Environment(\.colorScheme) private var scheme
    public let kind: PanKind

    public init(kind: PanKind) {
        self.kind = kind
    }

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        Text(kind.shortName)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(p.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(p.primaryLight)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
