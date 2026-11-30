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
import UniformTypeIdentifiers
import GeZiCore

public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme

    private static let allConcurrencyPresets = [8, 16, 32, 64, 128, 256, 512, 1024, 2048, 3000]

    public init() {}

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        ScrollView {
            HStack(alignment: .top, spacing: 16) {
                // Left Column: Network & Storage
                VStack(spacing: 16) {
                    networkCard(p: p)
                    storageCard(p: p)
                }
                .frame(maxWidth: .infinity)

                // Right Column: Window, Appearance, Player & Diagnostics
                VStack(spacing: 16) {
                    windowCard(p: p)
                    appearanceCard(p: p)
                    playerAndDiagnosticsCard(p: p)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(18)
        }
        .background(p.appBg)
    }

    // MARK: - Network & Concurrency Card

    private func networkCard(p: GeZiPalette) -> some View {
        let tierBinding = Binding<SpeedTier>(
            get: { appState.settings.speedTier },
            set: { appState.settings.speedTier = $0 }
        )
        let presets = appState.settings.speedTier.visiblePresets(from: Self.allConcurrencyPresets)

        return GeZiCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("网络与并发下载", icon: "speedometer", p: p)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("速度档位（单文件并发上限）")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(p.textPrimary)
                        Spacer()
                        SpeedTierSlider(tier: tierBinding)
                    }
                    Text(appState.settings.speedTier.hint)
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textTertiary)
                }

                Divider()

                // Per-pan concurrency pickers
                VStack(spacing: 10) {
                    ForEach(PanKind.allCases) { kind in
                        let binding = Binding<Int>(
                            get: { appState.settings.threads(for: kind) },
                            set: { appState.settings.setThreads($0, for: kind) }
                        )
                        let options = presets.contains(binding.wrappedValue)
                            ? presets
                            : (presets + [binding.wrappedValue]).sorted()

                        HStack {
                            Text("\(kind.displayName)单文件连接数")
                                .font(.system(size: 12.5))
                                .foregroundColor(p.textPrimary)
                            Spacer()
                            Picker("", selection: binding) {
                                ForEach(options, id: \.self) { n in
                                    Text("\(n) 路").tag(n)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 108)
                        }
                    }
                }

                Divider()

                HStack {
                    Text("同时下载文件数")
                        .font(.system(size: 12.5))
                        .foregroundColor(p.textPrimary)
                    Spacer()
                    Stepper(value: $appState.settings.concurrentTasks, in: 1...8) {
                        Text("\(appState.settings.concurrentTasks) 个")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("机械硬盘（HDD）并发封顶")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("当前下载目录磁盘介质：\(appState.currentDiskMedia.rawValue)")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Picker("", selection: $appState.settings.hddMaxConcurrency) {
                        ForEach([32, 64, 128, 256, 512], id: \.self) { n in
                            Text("\(n) 路").tag(n)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 108)
                }

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("使用系统代理")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("默认直连以启用多路独立 TCP 加速；开启代理时将走系统代理通道")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: $appState.settings.useSystemProxy)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - Storage & Verification Card

    private func storageCard(p: GeZiPalette) -> some View {
        GeZiCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("存储与完整性校验", icon: "externaldrive", p: p)

                VStack(alignment: .leading, spacing: 6) {
                    Text("默认下载目录")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(p.textPrimary)
                    HStack(spacing: 8) {
                        Text(appState.settings.downloadDir.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(p.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(p.surfaceSunken)
                            .clipShape(RoundedRectangle(cornerRadius: 7))

                        Button("选择…") { chooseDownloadDirectory() }
                            .buttonStyle(GeZiSecondaryButtonStyle())
                    }
                }

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下载完成后自动清理网盘临时转存副本")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("释放网盘空间，不影响已下载到本地的文件")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Toggle("", isOn: $appState.settings.autoCleanTransfer)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("严格哈希校验（SHA-256 / SHA-1 / MD5）")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("关闭时使用毫秒级结构与字节数校验；开启后逐字节校验网盘返回的真实哈希")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Toggle("", isOn: $appState.settings.strictVerify)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("清理残留分片与临时元数据")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("仅清理 24 小时前的 GeZi 临时分片，绝不误删 .part01.rar 等分卷包")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Button("立即扫描清理") {
                        let res = PartsSweeper.sweep(directories: [appState.settings.downloadDir])
                        if res.anythingDone {
                            appState.showToast("已清理 \(res.removed) 个残留文件，释放 \(FormatUtil.size(res.freedBytes))", level: .success)
                        } else {
                            appState.showToast("下载目录很干净，未发现过期残留分片", level: .info)
                        }
                    }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                }
            }
        }
    }

    // MARK: - Window & Background Behavior Card

    private func windowCard(p: GeZiPalette) -> some View {
        GeZiCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("窗口与后台行为", icon: "macwindow", p: p)

                HStack {
                    Text("点击主窗口关闭按钮时")
                        .font(.system(size: 12.5))
                        .foregroundColor(p.textPrimary)
                    Spacer()
                    Picker("", selection: $appState.settings.closeBehavior) {
                        ForEach(CloseBehavior.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自动监听剪贴板分享链接")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("复制夸克 / UC / 阿里 / 迅雷分享链接时自动填入并解析")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Toggle("", isOn: $appState.settings.clipboardMonitor)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下载期间防止 Mac 自动休眠")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textPrimary)
                        Text("使用 macOS IOKit 电源断言，所有任务结束后自动恢复正常休眠")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: $appState.settings.preventSleepWhileDownloading)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }

    // MARK: - Appearance Card

    private func appearanceCard(p: GeZiPalette) -> some View {
        GeZiCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("外观主题", icon: "paintbrush", p: p)

                HStack(spacing: 8) {
                    ForEach(ThemeMode.allCases) { mode in
                        let selected = (appState.settings.themeMode == mode)
                        Button {
                            appState.settings.themeMode = mode
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: themeIcon(mode))
                                Text(mode.displayName)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            }
                            .foregroundColor(selected ? p.primary : p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(selected ? p.primaryLight : p.surfaceSunken)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(selected ? p.primary : p.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Semantic palette preview strip
                HStack(spacing: 8) {
                    Text("当前调色板")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textTertiary)
                    Spacer()
                    ForEach([p.primary, p.success, p.warning, p.danger], id: \.self) { color in
                        Circle().fill(color).frame(width: 12, height: 12)
                    }
                }
            }
        }
    }

    // MARK: - Player & Diagnostics Card

    private func playerAndDiagnosticsCard(p: GeZiPalette) -> some View {
        let detected = PlayerLocator.detect(customPath: appState.settings.customPlayerPath)
        return GeZiCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("边下边播与脱敏诊断", icon: "play.tv", p: p)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("视频播放器")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(p.textPrimary)
                        if let detected {
                            Text("已检测到 \(detected.name)（\(detected.appPath)）")
                                .font(.system(size: 11))
                                .foregroundColor(p.success)
                        } else {
                            Text("未检测到 IINA / VLC，将使用系统默认应用打开")
                                .font(.system(size: 11))
                                .foregroundColor(p.textTertiary)
                        }
                    }
                    Spacer()
                    if !appState.settings.customPlayerPath.isEmpty {
                        Button("重置") { appState.settings.customPlayerPath = "" }
                            .buttonStyle(GeZiSecondaryButtonStyle())
                    }
                    Button("指定 .app…") { chooseCustomPlayer() }
                        .buttonStyle(GeZiSecondaryButtonStyle())
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导出脱敏诊断报告")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(p.textPrimary)
                        Text("自动隐藏所有 Cookie、Token 与用户目录，适合反馈 Issue 时附上")
                            .font(.system(size: 11))
                            .foregroundColor(p.textTertiary)
                    }
                    Spacer()
                    Button("导出 .txt") { exportDiagnostics() }
                        .buttonStyle(GeZiSecondaryButtonStyle())
                }
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String, icon: String, p: GeZiPalette) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(p.primary)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(p.textPrimary)
        }
    }

    private func themeIcon(_ mode: ThemeMode) -> String {
        switch mode {
        case .light: return "sun.max"
        case .dark: return "moon"
        case .system: return "laptopcomputer"
        }
    }

    private func chooseDownloadDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择下载目录"
        panel.directoryURL = URL(fileURLWithPath: appState.settings.downloadDir)
        if panel.runModal() == .OK, let url = panel.url {
            appState.settings.downloadDir = url.path
            appState.showToast("下载目录已更新", level: .success)
        }
    }

    private func chooseCustomPlayer() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "选择播放器"
        if panel.runModal() == .OK, let url = panel.url {
            appState.settings.customPlayerPath = url.path
            appState.showToast("已指定播放器：\(url.lastPathComponent)", level: .success)
        }
    }

    private func exportDiagnostics() {
        let report = DiagnosticsPack.buildReport(
            appVersion: GitHubReleaseChecker.currentVersion.description,
            speedTier: appState.settings.speedTier,
            panThreads: [
                .quark: appState.settings.threads(for: .quark),
                .uc: appState.settings.threads(for: .uc),
                .aliyun: appState.settings.threads(for: .aliyun),
                .xunlei: appState.settings.threads(for: .xunlei),
            ],
            concurrentTasks: appState.settings.concurrentTasks,
            downloadDir: appState.settings.downloadDir,
            recentLogs: appState.logs.map(\.message)
        )
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "gezi-macos-diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                appState.showToast("脱敏诊断报告已导出", level: .success)
            } catch {
                appState.showToast("导出失败：\(error.localizedDescription)", level: .error)
            }
        }
    }
}
