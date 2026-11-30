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

import Foundation
import AppKit
import SwiftUI
import IOKit.pwr_mgt
import GeZiCore

/// Prevents macOS idle system sleep while active downloads are running (`IOPMAssertionCreateWithName`).
public final class SleepGuard {
    private var assertionID: IOPMAssertionID = 0
    private var isActive = false

    public init() {}

    deinit {
        deactivate()
    }

    public func setActive(_ active: Bool) {
        if active { activate() } else { deactivate() }
    }

    public func activate() {
        guard !isActive else { return }
        let res = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "GeZi for macOS 正在下载文件" as CFString,
            &assertionID
        )
        if res == kIOReturnSuccess {
            isActive = true
        }
    }

    public func deactivate() {
        guard isActive else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isActive = false
    }
}

/// Locates VLC / IINA / custom media player on macOS for watch-while-downloading playback,
/// plus Finder reveal and folder opening.
public enum PlayerLocator {
    public struct DetectedPlayer: Equatable {
        public let name: String
        public let appPath: String
    }

    public static func detect(customPath: String = "") -> DetectedPlayer? {
        let fm = FileManager.default
        if !customPath.isEmpty && fm.fileExists(atPath: customPath) {
            let name = ((customPath as NSString).lastPathComponent as NSString).deletingPathExtension
            return DetectedPlayer(name: name, appPath: customPath)
        }
        let candidates: [(String, String)] = [
            ("IINA", "/Applications/IINA.app"),
            ("VLC", "/Applications/VLC.app"),
            ("IINA", (NSHomeDirectory() as NSString).appendingPathComponent("Applications/IINA.app")),
            ("VLC", (NSHomeDirectory() as NSString).appendingPathComponent("Applications/VLC.app")),
            ("Elmedia Player", "/Applications/Elmedia Player.app"),
        ]
        for (name, path) in candidates where fm.fileExists(atPath: path) {
            return DetectedPlayer(name: name, appPath: path)
        }
        return nil
    }

    /// Launches the media file for watch-while-downloading using VLC/IINA (or system default fallback).
    public static func playFile(at path: String, customPlayerPath: String = "") -> (ok: Bool, info: String) {
        let fileURL = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            return (false, "文件尚未写入磁盘，请等待几秒再试")
        }
        if let player = detect(customPath: customPlayerPath) {
            let appURL = URL(fileURLWithPath: player.appPath)
            let cfg = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: cfg) { _, _ in }
            return (true, "已使用 \(player.name) 打开播放")
        }
        NSWorkspace.shared.open(fileURL)
        return (true, "未检测到 VLC/IINA，已使用系统默认播放器打开")
    }

    public static func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let dir = url.deletingLastPathComponent()
            NSWorkspace.shared.open(dir)
        }
    }

    public static func openDirectory(_ path: String) {
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }
}

/// Native macOS Menu Bar tray (`NSStatusItem`) showing live speed and quick controls.
@MainActor
public final class TrayManager: NSObject {
    private var statusItem: NSStatusItem?
    private weak var appState: AppState?
    private var toggleMiniAction: (() -> Void)?
    private var showMainAction: (() -> Void)?
    private var quitAction: (() -> Void)?

    public func setup(
        appState: AppState,
        showMain: @escaping () -> Void,
        toggleMini: @escaping () -> Void,
        quit: @escaping () -> Void
    ) {
        self.appState = appState
        self.showMainAction = showMain
        self.toggleMiniAction = toggleMini
        self.quitAction = quit

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            if let sym = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "鸽子下载") {
                sym.isTemplate = true
                btn.image = sym
            } else {
                btn.title = "GeZi"
            }
            btn.imagePosition = .imageLeading
            btn.toolTip = "鸽子下载 for macOS"
        }
        self.statusItem = item
        rebuildMenu()
    }

    public func updateTitle(activeCount: Int, totalSpeedBps: Double) {
        guard let btn = statusItem?.button else { return }
        if activeCount > 0 && totalSpeedBps > 0 {
            btn.title = " \(FormatUtil.speed(totalSpeedBps))"
        } else if activeCount > 0 {
            btn.title = " \(activeCount)项"
        } else {
            btn.title = ""
        }
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let activeCount = appState?.activeDownloadCount ?? 0
        let speed = appState?.totalSpeedBps ?? 0
        let headerTitle = activeCount > 0
            ? "正在下载 \(activeCount) 项 · \(FormatUtil.speed(speed))"
            : "鸽子下载 · 空闲中"
        let headerItem = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        let showItem = NSMenuItem(title: "显示主窗口", action: #selector(onShowMain), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)

        let miniItem = NSMenuItem(title: "切换悬浮小窗", action: #selector(onToggleMini), keyEquivalent: "")
        miniItem.target = self
        menu.addItem(miniItem)

        let pauseTitle = activeCount > 0 ? "暂停全部任务" : "恢复已暂停任务"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(onTogglePauseAll), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出鸽子下载", action: #selector(onQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func onShowMain() { showMainAction?() }
    @objc private func onToggleMini() { toggleMiniAction?() }
    @objc private func onTogglePauseAll() { appState?.togglePauseResumeAll() }
    @objc private func onQuit() { quitAction?() }
}

/// Floating always-on-top Mini Speed Widget (`NSPanel`).
@MainActor
public final class MiniWindowController {
    private var panel: NSPanel?

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func toggle(appState: AppState, onOpenMain: @escaping () -> Void) {
        if let p = panel, p.isVisible {
            p.orderOut(nil)
            return
        }
        show(appState: appState, onOpenMain: onOpenMain)
    }

    public func show(appState: AppState, onOpenMain: @escaping () -> Void) {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 236, height: 68),
                styleMask: [.nonactivatingPanel, .hudWindow, .borderless],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = MiniWidgetView(onOpenMain: onOpenMain)
                .environmentObject(appState)
            p.contentView = NSHostingView(rootView: view)

            if let screen = NSScreen.main {
                let f = screen.visibleFrame
                p.setFrameOrigin(NSPoint(x: f.maxX - 256, y: f.minY + 36))
            }
            self.panel = p
        }
        panel?.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}

private struct MiniWidgetView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme
    let onOpenMain: () -> Void

    var body: some View {
        let p = GeZiPalette.for(scheme)
        let active = appState.activeDownloadCount
        let speed = appState.totalSpeedBps
        let avgProgress = appState.overallActiveProgress

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(active > 0 ? p.success : p.textTertiary)
                    .frame(width: 8, height: 8)
                Text(active > 0 ? FormatUtil.speed(speed) : "鸽子下载 · 空闲")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(p.textPrimary)
                Spacer()
                if active > 0 {
                    Text("\(active) 项")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(p.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(p.primaryLight)
                        .clipShape(Capsule())
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.surfaceSunken).frame(height: 5)
                    Capsule()
                        .fill(active > 0 ? p.primary : p.borderStrong)
                        .frame(width: max(0, geo.size.width * avgProgress), height: 5)
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 236, height: 68)
        .background(p.surface.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(p.borderStrong, lineWidth: 1)
        )
        .onTapGesture(count: 2) { onOpenMain() }
    }
}
