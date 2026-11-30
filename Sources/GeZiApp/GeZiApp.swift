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
import GeZiCore

@main
public struct GeZiApp: App {
    @NSApplicationDelegateAdaptor(GeZiAppDelegate.self) private var delegate
    @StateObject private var appState = AppState()

    public init() {}

    public var body: some Scene {
        WindowGroup("鸽子下载") {
            MainView()
                .environmentObject(appState)
                .preferredColorScheme(appState.settings.themeMode.colorScheme)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear {
                    delegate.attach(appState: appState)
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("任务") {
                Button("暂停 / 恢复全部") {
                    appState.togglePauseResumeAll()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("切换悬浮小窗") {
                    appState.miniWindow.toggle(appState: appState) {
                        delegate.showMainWindow()
                    }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                Button("打开下载目录") {
                    PlayerLocator.openDirectory(appState.settings.downloadDir)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
public final class GeZiAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private weak var appState: AppState?
    private weak var mainWindow: NSWindow?
    private var trayConfigured = false
    private var forceQuitting = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let icon = GeZiLogoLoader.loadImage() {
            NSApp.applicationIconImage = icon
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func attach(appState: AppState) {
        self.appState = appState
        if let win = NSApp.windows.first(where: { $0.canBecomeMain }) {
            self.mainWindow = win
            win.delegate = self
            win.title = "鸽子下载 — GeZi for macOS"
        }
        if !trayConfigured {
            trayConfigured = true
            appState.trayManager.setup(
                appState: appState,
                showMain: { [weak self] in self?.showMainWindow() },
                toggleMini: { [weak self, weak appState] in
                    guard let self, let appState else { return }
                    appState.miniWindow.toggle(appState: appState) {
                        self.showMainWindow()
                    }
                },
                quit: { [weak self] in
                    self?.forceQuitting = true
                    NSApp.terminate(nil)
                }
            )
        }
    }

    public func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let win = mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
            win.makeKeyAndOrderFront(nil)
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let appState else { return true }
        return appState.settings.closeBehavior == .quit
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !forceQuitting, let appState else { return true }
        switch appState.settings.closeBehavior {
        case .quit:
            forceQuitting = true
            NSApp.terminate(nil)
            return true
        case .minimizeToTray:
            sender.orderOut(nil)
            return false
        case .ask:
            let alert = NSAlert()
            alert.messageText = "关闭鸽子下载主窗口"
            alert.informativeText = appState.activeDownloadCount > 0
                ? "当前仍有 \(appState.activeDownloadCount) 个任务正在下载。最小化到菜单栏可在后台继续下载。"
                : "选择最小化到菜单栏常驻，或直接退出应用。"
            alert.addButton(withTitle: "最小化到菜单栏")
            alert.addButton(withTitle: "直接退出")
            alert.addButton(withTitle: "取消")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                sender.orderOut(nil)
                return false
            } else if resp == .alertSecondButtonReturn {
                forceQuitting = true
                NSApp.terminate(nil)
                return true
            }
            return false
        }
    }
}
