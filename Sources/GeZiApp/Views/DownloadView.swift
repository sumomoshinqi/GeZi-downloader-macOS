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
import GeZiProviders

public struct DownloadView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showQrScanner = false
    @State private var lastClickedIndex: Int? = nil
    @State private var confirmDeleteEntries: [PanFileEntry] = []
    @State private var showDeleteConfirm = false

    public init() {}

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 14) {
            topHeader(p: p)
            if appState.browseMode == .shareLink {
                shareBar(p: p)
            } else {
                myDriveBar(p: p)
            }
            fileBrowserCard(p: p)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.appBg)
        .sheet(isPresented: $showQrScanner) {
            QrScannerSheet { decoded in
                appState.shareUrlInput = decoded
                Task { await appState.parseShareInput() }
            }
        }
        .confirmationDialog(
            "确认将所选的 \(confirmDeleteEntries.count) 个云盘项目移入回收站？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("移入云盘回收站", role: .destructive) {
                let targets = confirmDeleteEntries
                Task { await appState.deleteOwnFiles(targets) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Top Header & Mode Switcher

    private func topHeader(p: GeZiPalette) -> some View {
        HStack(spacing: 12) {
            // Segmented mode switcher
            HStack(spacing: 3) {
                modeTab(title: "分享链接", icon: "link", mode: .shareLink, p: p)
                modeTab(title: "我的网盘", icon: "externaldrive.connected.to.line.below", mode: .myDrive, p: p)
            }
            .padding(3)
            .background(p.surfaceSunken)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(p.border, lineWidth: 1))

            Spacer()

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    appState.showFavoritesDrawer = false
                    appState.showHistoryDrawer.toggle()
                }
                Task { await appState.probeHistoryAndFavorites() }
            } label: {
                Label("解析历史 (\(appState.history.count))", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(GeZiSecondaryButtonStyle())

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    appState.showHistoryDrawer = false
                    appState.showFavoritesDrawer.toggle()
                }
                Task { await appState.probeHistoryAndFavorites() }
            } label: {
                Label("收藏夹 (\(appState.favorites.count))", systemImage: "star")
            }
            .buttonStyle(GeZiSecondaryButtonStyle())
        }
    }

    private func modeTab(title: String, icon: String, mode: BrowseMode, p: GeZiPalette) -> some View {
        let active = (appState.browseMode == mode)
        return Button {
            appState.browseMode = mode
            if mode == .myDrive {
                Task { await appState.loadMyDrive(pan: appState.browsePan, parentId: "0") }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
            }
            .foregroundColor(active ? p.textPrimary : p.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(active ? p.surface : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Share Link Input Card

    private func shareBar(p: GeZiPalette) -> some View {
        GeZiCard(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundColor(p.textTertiary)

                TextField("粘贴夸克 / UC / 阿里云盘 / 迅雷云盘分享链接或分享口令…", text: $appState.shareUrlInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(p.textPrimary)
                    .onSubmit { Task { await appState.parseShareInput() } }

                if !appState.shareUrlInput.isEmpty {
                    Button {
                        appState.shareUrlInput = ""
                        appState.sharePasscodeInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(p.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 18)

                TextField("提取码", text: $appState.sharePasscodeInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundColor(p.textPrimary)
                    .frame(width: 72)
                    .onSubmit { Task { await appState.parseShareInput() } }

                Button {
                    showQrScanner = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                .help("识别二维码图片（支持粘贴或拖拽）")

                Button {
                    Task { await appState.parseShareInput() }
                } label: {
                    if appState.isLoadingEntries {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 44)
                    } else {
                        Text("解析")
                            .frame(minWidth: 44)
                    }
                }
                .buttonStyle(GeZiSolidButtonStyle())
                .disabled(appState.isLoadingEntries)
            }
        }
    }

    // MARK: - My Drive Selector Bar

    private func myDriveBar(p: GeZiPalette) -> some View {
        GeZiCard(padding: 10) {
            HStack(spacing: 8) {
                ForEach(PanKind.allCases) { kind in
                    let active = (appState.browsePan == kind)
                    let loggedIn = appState.accountStatus[kind]?.isLoggedIn == true
                    Button {
                        Task { await appState.loadMyDrive(pan: kind, parentId: "0") }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(loggedIn ? p.success : p.textTertiary.opacity(0.45))
                                .frame(width: 6.5, height: 6.5)
                            Text(kind.displayName)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundColor(active ? p.primary : p.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(active ? p.primaryLight : p.surfaceSunken)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    let cur = appState.breadcrumbs.last?.id ?? "0"
                    Task { await appState.loadMyDrive(pan: appState.browsePan, parentId: cur, forceRefresh: true) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                .disabled(appState.isLoadingEntries)
            }
        }
    }

    // MARK: - File Browser Card

    private func fileBrowserCard(p: GeZiPalette) -> some View {
        GeZiCard(padding: 0) {
            VStack(spacing: 0) {
                // Breadcrumbs & selection header
                HStack(spacing: 6) {
                    if appState.breadcrumbs.isEmpty {
                        Text(appState.browseMode == .shareLink ? "尚未解析分享链接" : "选择网盘浏览文件")
                            .font(.system(size: 12))
                            .foregroundColor(p.textTertiary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(Array(appState.breadcrumbs.enumerated()), id: \.element.id) { idx, crumb in
                                    if idx > 0 {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(p.textTertiary)
                                    }
                                    Button(crumb.name) {
                                        Task { await appState.navigateToBreadcrumb(crumb) }
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12, weight: idx == appState.breadcrumbs.count - 1 ? .semibold : .medium))
                                    .foregroundColor(idx == appState.breadcrumbs.count - 1 ? p.textPrimary : p.primary)
                                }
                            }
                        }
                    }

                    Spacer()

                    if appState.browseMode == .shareLink, let ref = appState.activeShareRef {
                        Button {
                            let title = appState.currentEntries.first?.name ?? ref.shareId
                            appState.addFavorite(title: title, shareRef: ref)
                        } label: {
                            Label("收藏分享", systemImage: "star")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(p.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if !appState.currentEntries.isEmpty {
                        let allSelected = appState.selectedEntryIds.count == appState.currentEntries.count
                        Button(allSelected ? "取消全选" : "全选 (\(appState.currentEntries.count))") {
                            if allSelected {
                                appState.selectedEntryIds = []
                            } else {
                                appState.selectedEntryIds = Set(appState.currentEntries.map(\.id))
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(p.primary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(p.surfaceAlt)

                Divider()

                // File list content
                if appState.isLoadingEntries {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载文件列表…")
                            .font(.system(size: 12.5))
                            .foregroundColor(p.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !appState.browserError.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28))
                            .foregroundColor(p.warning)
                        Text(appState.browserError)
                            .font(.system(size: 13))
                            .foregroundColor(p.textSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 480)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else if appState.currentEntries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: appState.browseMode == .shareLink ? "tray.and.arrow.down" : "folder")
                            .font(.system(size: 32))
                            .foregroundColor(p.textTertiary)
                        Text(appState.browseMode == .shareLink
                             ? "在上方粘贴网盘分享链接或口令，或直接拖入二维码图片"
                             : "当前目录为空")
                            .font(.system(size: 13))
                            .foregroundColor(p.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(appState.currentEntries.enumerated()), id: \.element.id) { index, entry in
                                fileRow(entry: entry, index: index, p: p)
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }

                Divider()

                // Bottom action bar
                bottomActionBar(p: p)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fileRow(entry: PanFileEntry, index: Int, p: GeZiPalette) -> some View {
        let isSelected = appState.selectedEntryIds.contains(entry.id)
        let currentPan: PanKind = (appState.browseMode == .shareLink) ? (appState.activeShareRef?.kind ?? .quark) : appState.browsePan

        return HStack(spacing: 10) {
            Button {
                toggleSelection(entry: entry, index: index)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundColor(isSelected ? p.primary : p.textTertiary)
            }
            .buttonStyle(.plain)

            FileTypeIconView(name: entry.name, isDir: entry.isDir)

            Text(entry.name)
                .font(.system(size: 13, weight: entry.isDir ? .medium : .regular))
                .foregroundColor(p.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Text(entry.isDir ? "文件夹" : FormatUtil.size(entry.size))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(p.textTertiary)
                .frame(width: 84, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isSelected ? p.primaryLight.opacity(0.65) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if entry.isDir {
                Task { await appState.openFolder(entry) }
            } else {
                Task { await appState.enqueueDownload(entries: [entry], transferFree: false) }
            }
        }
        .onTapGesture(count: 1) {
            handleRowClick(entry: entry, index: index)
        }
        .contextMenu {
            if entry.isDir {
                Button("打开文件夹") {
                    Task { await appState.openFolder(entry) }
                }
            }
            Button("下载") {
                let targets = selectionOrSingle(entry)
                Task { await appState.enqueueDownload(entries: targets, transferFree: false) }
            }
            if appState.browseMode == .shareLink && currentPan.supportsTransferFree {
                Button("免转存下载（不占云盘空间）") {
                    let targets = selectionOrSingle(entry)
                    Task { await appState.enqueueDownload(entries: targets, transferFree: true) }
                }
            }
            if !entry.isDir {
                Button("导出直链 / 命令…") {
                    let targets = selectionOrSingle(entry)
                    Task { await appState.exportDirectLinks(for: targets, transferFree: true) }
                }
            }
            if appState.browseMode == .shareLink, let ref = appState.activeShareRef {
                Divider()
                Button("收藏此项目") {
                    appState.addFavorite(title: entry.name, shareRef: ref, entry: entry)
                }
            }
            if appState.browseMode == .myDrive {
                Divider()
                Button("从网盘删除（移入回收站）", role: .destructive) {
                    confirmDeleteEntries = selectionOrSingle(entry)
                    showDeleteConfirm = true
                }
            }
        }
    }

    private func bottomActionBar(p: GeZiPalette) -> some View {
        let selectedEntries = appState.currentEntries.filter { appState.selectedEntryIds.contains($0.id) }
        let totalSelectedSize = selectedEntries.filter { !$0.isDir }.reduce(Int64(0)) { $0 + $1.size }
        let currentPan: PanKind = (appState.browseMode == .shareLink) ? (appState.activeShareRef?.kind ?? .quark) : appState.browsePan

        return HStack(spacing: 10) {
            if selectedEntries.isEmpty {
                Text("共 \(appState.currentEntries.count) 项")
                    .font(.system(size: 12))
                    .foregroundColor(p.textTertiary)
            } else {
                Text("已选 \(selectedEntries.count) 项\(totalSelectedSize > 0 ? " · \(FormatUtil.size(totalSelectedSize))" : "")")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(p.primary)
            }

            Spacer()

            Button("导出直链") {
                let targets = selectedEntries.isEmpty ? appState.currentEntries : selectedEntries
                Task { await appState.exportDirectLinks(for: targets, transferFree: true) }
            }
            .buttonStyle(GeZiSecondaryButtonStyle())
            .disabled(appState.currentEntries.isEmpty)

            if appState.browseMode == .shareLink && currentPan.supportsTransferFree {
                Button("免转存下载") {
                    let targets = selectedEntries.isEmpty ? appState.currentEntries : selectedEntries
                    Task { await appState.enqueueDownload(entries: targets, transferFree: true) }
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                .disabled(appState.currentEntries.isEmpty)
            }

            Button("下载全部") {
                Task { await appState.enqueueDownload(entries: appState.currentEntries, transferFree: false) }
            }
            .buttonStyle(GeZiSecondaryButtonStyle())
            .disabled(appState.currentEntries.isEmpty)

            Button("下载选中 (\(selectedEntries.count))") {
                Task { await appState.enqueueDownload(entries: selectedEntries, transferFree: false) }
            }
            .buttonStyle(GeZiSolidButtonStyle())
            .disabled(selectedEntries.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(p.surfaceAlt)
    }

    // MARK: - Selection Helpers (⇧ Range Select & ⌘ Multi-Select)

    private func toggleSelection(entry: PanFileEntry, index: Int) {
        if appState.selectedEntryIds.contains(entry.id) {
            appState.selectedEntryIds.remove(entry.id)
        } else {
            appState.selectedEntryIds.insert(entry.id)
        }
        lastClickedIndex = index
    }

    private func handleRowClick(entry: PanFileEntry, index: Int) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor = lastClickedIndex {
            let lo = min(anchor, index)
            let hi = max(anchor, index)
            for i in lo...hi where i >= 0 && i < appState.currentEntries.count {
                appState.selectedEntryIds.insert(appState.currentEntries[i].id)
            }
        } else if flags.contains(.command) {
            toggleSelection(entry: entry, index: index)
        } else {
            appState.selectedEntryIds = [entry.id]
            lastClickedIndex = index
        }
    }

    private func selectionOrSingle(_ entry: PanFileEntry) -> [PanFileEntry] {
        if appState.selectedEntryIds.contains(entry.id) {
            return appState.currentEntries.filter { appState.selectedEntryIds.contains($0.id) }
        }
        return [entry]
    }
}
