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
import GeZiProviders
import GeZiDownloadEngine

public struct MainView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var isDropTargeted = false

    public init() {}

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        ZStack {
            HStack(spacing: 0) {
                sidebar(p: p)
                Rectangle()
                    .fill(p.border)
                    .frame(width: 1)
                mainContent(p: p)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(p.appBg)

            // Slide-over History & Favorites drawers
            if appState.showHistoryDrawer || appState.showFavoritesDrawer {
                p.overlay
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) {
                            appState.showHistoryDrawer = false
                            appState.showFavoritesDrawer = false
                        }
                    }

                HStack {
                    Spacer()
                    if appState.showHistoryDrawer {
                        HistoryDrawerView()
                            .transition(.move(edge: .trailing))
                    } else if appState.showFavoritesDrawer {
                        FavoritesDrawerView()
                            .transition(.move(edge: .trailing))
                    }
                }
            }

            // Floating Dynamic Island Toast
            if let toast = appState.toast {
                VStack {
                    ToastIslandView(toast: toast)
                        .padding(.top, 14)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Drag-and-drop overlay indicator
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(p.primary, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                    .background(p.primary.opacity(0.08).clipShape(RoundedRectangle(cornerRadius: 14)))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundColor(p.primary)
                            Text("松开以解析网盘链接或二维码图片")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(p.textPrimary)
                        }
                        .padding(20)
                        .background(p.surface.opacity(0.95))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    )
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: appState.toast?.id)
        .animation(.easeOut(duration: 0.2), value: appState.showHistoryDrawer)
        .animation(.easeOut(duration: 0.2), value: appState.showFavoritesDrawer)
        .onDrop(of: [.fileURL, .image, .plainText, .url], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .sheet(isPresented: $appState.showPendingSheet) {
            PendingResumeSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showExportSheet) {
            ExportLinksSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showUpdateSheet) {
            UpdatePromptSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showCompletedSheet) {
            CompletedHistorySheet()
                .environmentObject(appState)
        }
    }

    // MARK: - Left Sidebar

    private func sidebar(p: GeZiPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand mark
            HStack(spacing: 10) {
                if let img = GeZiLogoLoader.loadImage() {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    Image(systemName: "paperplane.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(p.primary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("鸽子下载")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(p.textPrimary)
                    Text("macOS · v\(GitHubReleaseChecker.currentVersion.description)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(p.textTertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            // Navigation items
            VStack(spacing: 4) {
                ForEach(NavTab.allCases) { tab in
                    sidebarItem(tab: tab, p: p)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Helpful keycap hints
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    keycap("⇧", p: p)
                    keycap("⌘", p: p)
                    Text("点击可多选文件")
                        .font(.system(size: 10.5))
                        .foregroundColor(p.textTertiary)
                }
                HStack(spacing: 5) {
                    keycap("右键", p: p)
                    Text("免转存下载（夸克/UC）")
                        .font(.system(size: 10.5))
                        .foregroundColor(p.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            // Bottom-left Risk Advisor / Disk Status Card
            advisorCard(p: p)
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
        }
        .frame(width: 204)
        .background(p.surfaceAlt)
    }

    private func sidebarItem(tab: NavTab, p: GeZiPalette) -> some View {
        let selected = (appState.selectedTab == tab)
        return Button {
            appState.selectedTab = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? p.primary : p.textSecondary)
                    .frame(width: 20)

                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundColor(selected ? p.textPrimary : p.textSecondary)

                Spacer()

                if tab == .tasks && appState.activeDownloadCount > 0 {
                    Text("\(appState.activeDownloadCount)")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(p.textOnPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(p.primary)
                        .clipShape(Capsule())
                } else if tab == .tasks && !appState.pendingRecords.isEmpty {
                    Circle()
                        .fill(p.warning)
                        .frame(width: 7, height: 7)
                } else if tab == .about && appState.hasUnseenUpdate {
                    Circle()
                        .fill(p.danger)
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(selected ? p.primaryLight : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func keycap(_ text: String, p: GeZiPalette) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundColor(p.textSecondary)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(p.borderStrong, lineWidth: 0.8))
    }

    private func advisorCard(p: GeZiPalette) -> some View {
        let activePan: PanKind = (appState.browseMode == .shareLink ? appState.activeShareRef?.kind : appState.browsePan) ?? .quark
        let verdict = appState.advisorVerdict(for: activePan)
        let disk = appState.currentDiskMedia

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: verdict.ready ? "shield.checkered" : "internaldrive")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(verdict.ready ? (verdict.redLine > 0 ? p.warning : p.success) : p.primary)
                Text(verdict.ready ? "风控参谋 · \(activePan.shortName)" : "存储介质")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(p.textPrimary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if appState.totalSpeedBps > 0 {
                    Text(FormatUtil.speed(appState.totalSpeedBps))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(p.success)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            if verdict.ready {
                if verdict.suggestMax > 0 {
                    Text("建议并发 \(verdict.suggestMin)–\(verdict.suggestMax) 路")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(p.textSecondary)
                }
                if verdict.redLine > 0 {
                    Text("风控红线：≥ \(verdict.redLine) 曾触发限流")
                        .font(.system(size: 10.5))
                        .foregroundColor(p.warning)
                } else if verdict.bestPeakBps > 0 {
                    Text("历史峰值 \(FormatUtil.speed(Double(verdict.bestPeakBps)))")
                        .font(.system(size: 10.5))
                        .foregroundColor(p.textTertiary)
                }
            } else {
                Text("\(disk.rawValue) · \(appState.settings.speedTier.name)档（≤\(appState.settings.speedTier.ceiling)）")
                    .font(.system(size: 10.5))
                    .foregroundColor(p.textSecondary)
                Text("完成 \(AdvisorEngine.minSamples) 次下载后启用参谋")
                    .font(.system(size: 10))
                    .foregroundColor(p.textTertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.surface)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.border, lineWidth: 1))
    }

    // MARK: - Main Content Area

    @ViewBuilder
    private func mainContent(p: GeZiPalette) -> some View {
        switch appState.selectedTab {
        case .download:
            DownloadView()
        case .tasks:
            TasksView()
        case .settings:
            SettingsView()
        case .login:
            LoginView()
        case .about:
            AboutView()
        }
    }

    // MARK: - Drag & Drop Handler (URLs, Text, QR Image Files)

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    if let img = NSImage(contentsOf: url) {
                        let payloads = QrImageTool.decode(image: img)
                        Task { @MainActor in
                            if let first = payloads.first {
                                appState.shareUrlInput = first
                                appState.selectedTab = .download
                                appState.showToast("已识别二维码内容，正在解析…", level: .success)
                                await appState.parseShareInput()
                            } else {
                                appState.showToast("未能从拖入图片中识别出二维码", level: .warning)
                            }
                        }
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String?
                    if let s = item as? String {
                        text = s
                    } else if let d = item as? Data {
                        text = String(data: d, encoding: .utf8)
                    } else {
                        text = nil
                    }
                    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    Task { @MainActor in
                        appState.shareUrlInput = text
                        appState.selectedTab = .download
                        await appState.parseShareInput()
                    }
                }
                return true
            }
        }
        return false
    }
}
