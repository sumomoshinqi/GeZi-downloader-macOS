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

public struct TasksView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 12) {
            toolbar(p: p)
            taskListCard(p: p)
            if appState.showLogDrawer {
                logDrawer(p: p)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.appBg)
    }

    // MARK: - Top Toolbar & Filter Pills

    private func toolbar(p: GeZiPalette) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                // Filter pills
                HStack(spacing: 4) {
                    ForEach(TaskFilter.allCases) { f in
                        let active = (appState.taskFilter == f)
                        Button {
                            appState.taskFilter = f
                        } label: {
                            Text(f.rawValue)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundColor(active ? p.textPrimary : p.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(active ? p.surface : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(p.surfaceSunken)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(p.border, lineWidth: 1))

                Spacer()

                if appState.totalSpeedBps > 0 {
                    HStack(spacing: 5) {
                        Circle().fill(p.success).frame(width: 7, height: 7)
                        Text(FormatUtil.speed(appState.totalSpeedBps))
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(p.textPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(p.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(p.border, lineWidth: 1))
                }

                Button {
                    appState.togglePauseResumeAll()
                } label: {
                    Label(
                        appState.activeDownloadCount > 0 ? "暂停全部" : "恢复全部",
                        systemImage: appState.activeDownloadCount > 0 ? "pause.fill" : "play.fill"
                    )
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                .disabled(appState.tasks.isEmpty)

                Button("清空已完成") {
                    appState.clearCompletedTasks()
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
            }

            HStack(spacing: 8) {
                Button {
                    appState.showPendingSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("未完成 \(appState.pendingRecords.count)")
                        if !appState.pendingRecords.isEmpty {
                            Circle().fill(p.danger).frame(width: 6.5, height: 6.5)
                        }
                    }
                }
                .buttonStyle(GeZiSecondaryButtonStyle())

                Button {
                    appState.showCompletedSheet = true
                } label: {
                    Label("下载历史 (\(appState.completedRecords.count))", systemImage: "checkmark.circle")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())

                Button {
                    PlayerLocator.openDirectory(appState.settings.downloadDir)
                } label: {
                    Label("打开下载目录", systemImage: "folder")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())

                Spacer()

                Button {
                    appState.miniWindow.toggle(appState: appState) {
                        NSApp.activate(ignoringOtherApps: true)
                        NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
                    }
                } label: {
                    Label("悬浮小窗", systemImage: "macwindow.on.rectangle")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        appState.showLogDrawer.toggle()
                    }
                } label: {
                    Label("运行日志", systemImage: "terminal")
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
            }
        }
    }

    // MARK: - Task List

    private func taskListCard(p: GeZiPalette) -> some View {
        GeZiCard(padding: 0) {
            if appState.filteredTasks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle")
                        .font(.system(size: 32))
                        .foregroundColor(p.textTertiary)
                    Text("暂无符合条件的下载任务")
                        .font(.system(size: 13))
                        .foregroundColor(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.filteredTasks) { task in
                            TaskRowView(item: task)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Collapsible Log Drawer

    private func logDrawer(p: GeZiPalette) -> some View {
        GeZiCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("脱敏运行日志（共 \(appState.logs.count) 条）", systemImage: "terminal")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.textPrimary)
                    Spacer()
                    Button("复制") {
                        let text = appState.logs.map { formatLogLine($0) }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        appState.showToast("已复制运行日志", level: .info)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(p.primary)

                    Button("清空") {
                        appState.logs.removeAll()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(p.textSecondary)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(appState.logs.suffix(200).reversed()) { entry in
                            Text(formatLogLine(entry))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(p.textSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(height: 130)
                .padding(8)
                .background(p.surfaceSunken)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func formatLogLine(_ entry: LogEntry) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let ts = df.string(from: entry.timestamp)
        let suffix = entry.repeatCount > 1 ? " (×\(entry.repeatCount))" : ""
        return "[\(ts)] \(entry.message)\(suffix)"
    }
}

private struct TaskRowView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var item: DownloadTaskItem

    var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FileTypeIconView(name: item.fileName, isDir: false)
                PanBadgeView(kind: item.panKind)

                if item.isTransferFree {
                    Text("免转存")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(p.success)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(p.success.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }

                Text(item.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(p.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                statusPill(p: p)
                actionButtons(p: p)
            }

            LaneStripView(lanes: item.laneProgress, isCompleted: item.state == .completed)

            HStack(spacing: 12) {
                Text("\(FormatUtil.size(item.downloadedBytes)) / \(item.totalBytes > 0 ? FormatUtil.size(item.totalBytes) : "未知")")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(p.textSecondary)

                Text(FormatUtil.percent(item.downloadedBytes, item.totalBytes))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(item.state == .completed ? p.success : p.primary)

                if item.state == .downloading {
                    Text(FormatUtil.speed(item.speedBps))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(p.success)

                    if item.activeConnections > 0 {
                        Text("\(item.activeConnections)/\(item.targetConnections) 路")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(p.textTertiary)
                    }

                    if item.speedBps > 0 && item.totalBytes > item.downloadedBytes {
                        let etaSec = Double(item.totalBytes - item.downloadedBytes) / item.speedBps
                        Text("剩余 \(FormatUtil.eta(seconds: etaSec))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(p.textTertiary)
                    }
                } else if item.state == .completed && item.peakSpeedBps > 0 {
                    Text("峰值 \(FormatUtil.speed(Double(item.peakSpeedBps)))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(p.textTertiary)
                }

                Spacer()

                if !item.statusDetail.isEmpty {
                    Text(item.statusDetail)
                        .font(.system(size: 11))
                        .foregroundColor(item.state == .failed ? p.danger : p.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contextMenu {
            if item.state == .downloading || item.state == .queued {
                Button("暂停") { appState.pauseTask(item) }
            }
            if item.state == .paused || item.state == .failed {
                Button("继续 / 重试") { appState.resumeTask(item) }
            }
            if item.isPlayableMedia {
                Button("边下边播（VLC / IINA）") {
                    let res = PlayerLocator.playFile(at: item.destinationPath, customPlayerPath: appState.settings.customPlayerPath)
                    appState.showToast(res.info, level: res.ok ? .success : .warning)
                }
            }
            Button("在 Finder 中显示") {
                PlayerLocator.revealInFinder(item.destinationPath)
            }
            Divider()
            Button("取消并删除本地分片", role: .destructive) {
                appState.cancelTask(item)
            }
        }
    }

    private func statusPill(p: GeZiPalette) -> some View {
        let fg: Color
        let bg: Color
        switch item.state {
        case .completed:
            fg = p.success; bg = p.success.opacity(0.14)
        case .failed:
            fg = p.danger; bg = p.dangerLight
        case .paused:
            fg = p.warning; bg = p.warningLight
        case .downloading:
            fg = p.primary; bg = p.primaryLight
        default:
            fg = p.textSecondary; bg = p.surfaceSunken
        }
        return Text(item.state.rawValue)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(bg)
            .clipShape(Capsule())
    }

    private func actionButtons(p: GeZiPalette) -> some View {
        HStack(spacing: 4) {
            if item.isPlayableMedia && (item.state == .downloading || item.state == .paused || item.state == .completed) {
                iconButton("play.rectangle", help: "边下边播（VLC / IINA）", color: p.primary) {
                    let res = PlayerLocator.playFile(at: item.destinationPath, customPlayerPath: appState.settings.customPlayerPath)
                    appState.showToast(res.info, level: res.ok ? .success : .warning)
                }
            }

            if item.state == .downloading || item.state == .queued || item.state == .preparing {
                iconButton("pause.circle", help: "暂停", color: p.textSecondary) {
                    appState.pauseTask(item)
                }
            } else if item.state == .paused || item.state == .failed {
                iconButton("play.circle", help: "继续 / 重试", color: p.primary) {
                    appState.resumeTask(item)
                }
            }

            iconButton("folder", help: "在 Finder 中显示", color: p.textSecondary) {
                PlayerLocator.revealInFinder(item.destinationPath)
            }

            if item.state == .completed {
                iconButton("xmark", help: "从列表移除", color: p.textTertiary) {
                    appState.removeTaskRow(item)
                }
            } else {
                iconButton("trash", help: "取消并清理残留", color: p.danger) {
                    appState.cancelTask(item)
                }
            }
        }
    }

    private func iconButton(_ systemName: String, help: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(color)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
