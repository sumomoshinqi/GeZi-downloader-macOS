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

// MARK: - 1. History Slide-Over Drawer

public struct HistoryDrawerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var editingId: UUID? = nil
    @State private var draftTitle: String = ""

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 0) {
            HStack {
                Text("解析历史 (\(appState.history.count))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                Button("检测有效性") {
                    Task {
                        await appState.probeHistoryAndFavorites()
                        appState.showToast("已完成历史链接状态检测", level: .info)
                    }
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                Button {
                    appState.showHistoryDrawer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(p.surfaceAlt)

            Divider()

            if appState.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 28))
                        .foregroundColor(p.textTertiary)
                    Text("暂无解析历史")
                        .font(.system(size: 12.5))
                        .foregroundColor(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.history) { entry in
                            historyRow(entry: entry, p: p)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .frame(width: 390)
        .frame(maxHeight: .infinity)
        .background(p.surface)
        .overlay(Rectangle().fill(p.border).frame(width: 1), alignment: .leading)
        .shadow(color: Color.black.opacity(0.18), radius: 16, x: -4)
    }

    private func historyRow(entry: HistoryEntry, p: GeZiPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PanBadgeView(kind: entry.shareRef.kind)
                if entry.probeStatus == .invalid {
                    Text("已失效")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(p.danger)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(p.dangerLight)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if editingId == entry.id {
                    TextField("重命名", text: $draftTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            appState.renameHistory(entry.id, to: draftTitle)
                            editingId = nil
                        }
                } else {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(p.textPrimary)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Text(entry.shareRef.canonicalUrl)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(p.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                Button("打开") {
                    appState.shareUrlInput = entry.shareRef.canonicalUrl
                    appState.sharePasscodeInput = entry.shareRef.passcode
                    appState.showHistoryDrawer = false
                    appState.selectedTab = .download
                    Task { await appState.parseShareInput() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(p.primary)

                Button {
                    appState.addFavorite(title: entry.title, shareRef: entry.shareRef)
                } label: {
                    Image(systemName: "star")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    if editingId == entry.id {
                        appState.renameHistory(entry.id, to: draftTitle)
                        editingId = nil
                    } else {
                        draftTitle = entry.title
                        editingId = entry.id
                    }
                } label: {
                    Image(systemName: editingId == entry.id ? "checkmark" : "pencil")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    appState.deleteHistory(entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.danger)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - 2. Favorites Slide-Over Drawer

public struct FavoritesDrawerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var editingId: UUID? = nil
    @State private var draftTitle: String = ""

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 0) {
            HStack {
                Text("收藏夹 (\(appState.favorites.count)/\(FavoriteStore.maxItems))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                Button("检测失效") {
                    Task {
                        await appState.probeHistoryAndFavorites()
                        appState.showToast("已完成收藏链接检测", level: .info)
                    }
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                Button {
                    appState.showFavoritesDrawer = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(p.surfaceAlt)

            Divider()

            if appState.favorites.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "star")
                        .font(.system(size: 28))
                        .foregroundColor(p.textTertiary)
                    Text("暂无收藏项目")
                        .font(.system(size: 12.5))
                        .foregroundColor(p.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.favorites) { fav in
                            favoriteRow(fav: fav, p: p)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
            }
        }
        .frame(width: 390)
        .frame(maxHeight: .infinity)
        .background(p.surface)
        .overlay(Rectangle().fill(p.border).frame(width: 1), alignment: .leading)
        .shadow(color: Color.black.opacity(0.18), radius: 16, x: -4)
    }

    private func favoriteRow(fav: FavoriteItem, p: GeZiPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                PanBadgeView(kind: fav.shareRef.kind)
                if fav.probeStatus == .invalid {
                    Text("已失效")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(p.danger)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(p.dangerLight)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if editingId == fav.id {
                    TextField("重命名", text: $draftTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            appState.renameFavorite(fav.id, to: draftTitle)
                            editingId = nil
                        }
                } else {
                    Text(fav.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(p.textPrimary)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Text(fav.shareRef.canonicalUrl)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(p.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                Button("解析") {
                    appState.shareUrlInput = fav.shareRef.canonicalUrl
                    appState.sharePasscodeInput = fav.shareRef.passcode
                    appState.showFavoritesDrawer = false
                    appState.selectedTab = .download
                    Task { await appState.parseShareInput() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(p.primary)

                Button {
                    if editingId == fav.id {
                        appState.renameFavorite(fav.id, to: draftTitle)
                        editingId = nil
                    } else {
                        draftTitle = fav.title
                        editingId = fav.id
                    }
                } label: {
                    Image(systemName: editingId == fav.id ? "checkmark" : "pencil")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.textSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    appState.deleteFavorite(fav.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.danger)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - 3. Pending Resume Sheet

public struct PendingResumeSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var selectedIds: Set<UUID> = []

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("发现未完成的下载任务（\(appState.pendingRecords.count)）")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(p.textPrimary)
                    Text("本地 .geziresume 断点状态已保留，可一键继续或彻底丢弃。")
                        .font(.system(size: 12))
                        .foregroundColor(p.textSecondary)
                }
                Spacer()
            }

            if appState.pendingRecords.isEmpty {
                Text("当前没有未完成的任务。")
                    .font(.system(size: 13))
                    .foregroundColor(p.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(appState.pendingRecords) { rec in
                            let checked = selectedIds.contains(rec.id)
                            HStack(spacing: 10) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .foregroundColor(checked ? p.primary : p.textTertiary)
                                PanBadgeView(kind: rec.panKind)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.fileName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(p.textPrimary)
                                        .lineLimit(1)
                                    let progressSummary = "\(FormatUtil.size(rec.downloadedBytes)) / \(FormatUtil.size(rec.totalBytes)) (\(FormatUtil.percent(rec.downloadedBytes, rec.totalBytes)))"
                                    Text(progressSummary)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(p.textTertiary)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(p.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if checked { selectedIds.remove(rec.id) } else { selectedIds.insert(rec.id) }
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            }

            HStack {
                Button("丢弃选中") {
                    let chosen = appState.pendingRecords.filter { selectedIds.contains($0.id) }
                    appState.discardPendingRecords(chosen)
                    if appState.pendingRecords.isEmpty { dismiss() }
                }
                .buttonStyle(GeZiSecondaryButtonStyle())
                .disabled(selectedIds.isEmpty)

                Spacer()

                Button("稍后再说") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())

                Button("继续下载 (\(selectedIds.count))") {
                    let chosen = appState.pendingRecords.filter { selectedIds.contains($0.id) }
                    appState.resumePendingRecords(chosen)
                    dismiss()
                }
                .buttonStyle(GeZiSolidButtonStyle())
                .disabled(selectedIds.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(p.appBg)
        .onAppear {
            selectedIds = Set(appState.pendingRecords.map(\.id))
        }
    }
}

// MARK: - 4. Quark QR Code Login Sheet

public struct QrLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public let onSuccess: (String) -> Void

    @State private var qrImage: NSImage? = nil
    @State private var statusText: String = "正在获取夸克登录二维码…"
    @State private var isError: Bool = false
    @State private var pollTask: Task<Void, Never>? = nil

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 16) {
            Text("夸克网盘 · 扫码登录")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(p.textPrimary)

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.white)
                    .frame(width: 224, height: 224)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.borderStrong, lineWidth: 1))

                if let img = qrImage {
                    Image(nsImage: img)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 204, height: 204)
                } else {
                    ProgressView()
                }
            }

            Text(statusText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isError ? p.danger : p.textSecondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                Button("刷新二维码") { startLoginFlow() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button("关闭") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }
        }
        .padding(24)
        .frame(width: 360)
        .background(p.appBg)
        .onAppear { startLoginFlow() }
        .onDisappear { pollTask?.cancel() }
    }

    private func startLoginFlow() {
        pollTask?.cancel()
        qrImage = nil
        isError = false
        statusText = "正在获取夸克登录二维码…"

        pollTask = Task {
            let svc = LoginQrService()
            let res = await svc.getQrCode()
            if Task.isCancelled { return }
            guard res.ok else {
                await MainActor.run {
                    isError = true
                    statusText = res.error
                }
                return
            }

            let img = QrImageTool.generateImage(from: res.qrUrl, size: 240)
            await MainActor.run {
                qrImage = img
                statusText = "请使用夸克 App 扫描二维码"
            }

            do {
                let poll = try await svc.pollForTicket(token: res.token, timeoutSeconds: 180) { stage in
                    Task { @MainActor in
                        switch stage.stage {
                        case .waitingScan:
                            statusText = "请使用夸克 App 扫描二维码"
                        case .scannedWaitConfirm:
                            statusText = "已扫码，请在手机端点击确认登录…"
                        case .expired:
                            isError = true
                            statusText = "二维码已过期，请点击刷新"
                        case .gotTicket:
                            statusText = "已确认，正在换取登录会话…"
                        }
                    }
                }
                if Task.isCancelled { return }
                guard poll.stage == .gotTicket else {
                    await MainActor.run {
                        isError = true
                        statusText = "二维码已失效，请点击刷新重试"
                    }
                    return
                }
                let exchanged = await svc.exchangeTicket(poll.ticket)
                await MainActor.run {
                    if exchanged.ok {
                        statusText = "登录成功！"
                        onSuccess(exchanged.cookie)
                        dismiss()
                    } else {
                        isError = true
                        statusText = exchanged.error
                    }
                }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run {
                        isError = true
                        statusText = "扫码状态轮询中断：\(error.localizedDescription)"
                    }
                }
            }
        }
    }
}

// MARK: - 5. QR Image Scanner Sheet (Apple Vision)

public struct QrScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public let onDecoded: (String) -> Void

    @State private var statusText: String = "支持 ⌘V 粘贴截图、拖入二维码图片或从文件选择"
    @State private var isDropTarget = false

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(spacing: 16) {
            Text("识别网盘分享二维码")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(p.textPrimary)

            VStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 38))
                    .foregroundColor(isDropTarget ? p.primary : p.textTertiary)
                Text(statusText)
                    .font(.system(size: 12.5))
                    .foregroundColor(p.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 160)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isDropTarget ? p.primary : p.borderStrong, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTarget) { providers in
                handleImageDrop(providers)
            }

            HStack(spacing: 10) {
                Button("从剪贴板粘贴图片") { decodeClipboardImage() }
                    .buttonStyle(GeZiSolidButtonStyle())
                Button("选择图片文件…") { chooseImageFile() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(p.appBg)
    }

    private func decodeClipboardImage() {
        let pb = NSPasteboard.general
        if let img = NSImage(pasteboard: pb) {
            processImage(img)
        } else {
            statusText = "剪贴板中未检测到图片，请先截图或复制二维码图片"
        }
    }

    private func chooseImageFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) {
            processImage(img)
        }
    }

    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil),
                      let img = NSImage(contentsOf: url) else { return }
                Task { @MainActor in processImage(img) }
            }
            return true
        }
        return false
    }

    private func processImage(_ image: NSImage) {
        let payloads = QrImageTool.decode(image: image)
        if let first = payloads.first {
            onDecoded(first)
            dismiss()
        } else {
            statusText = "未能从该图片中识别出二维码，请尝试更清晰的截图"
        }
    }
}

// MARK: - 6. Export Direct Links Sheet

public struct ExportLinksSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var format: LinkExporter.Format = .aria2

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        let profile = PanClientProfile.for(appState.exportModalPan)
        let cookie: String = {
            switch appState.exportModalPan {
            case .quark: return appState.settings.quarkCookie
            case .uc: return appState.settings.ucCookie
            default: return ""
            }
        }()
        let rendered = LinkExporter.build(
            items: appState.exportModalItems,
            userAgent: profile.downloadUserAgent,
            cookie: cookie,
            referer: profile.referer,
            format: format
        )

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("导出下载直链（\(appState.exportModalPan.displayName) · \(appState.exportModalItems.count) 项）")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                Picker("导出格式", selection: $format) {
                    ForEach(LinkExporter.Format.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }

            if appState.exportModalPan == .quark || appState.exportModalPan == .uc {
                Text("提示：夸克 / UC 直链校验 Cookie 与 Referer，使用 aria2c / curl / Motrix 时请保留完整请求头。")
                    .font(.system(size: 11.5))
                    .foregroundColor(p.warning)
            }

            ScrollView {
                Text(rendered)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(p.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 280)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderStrong, lineWidth: 1))

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button("复制全部") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rendered, forType: .string)
                    appState.showToast("已复制到剪贴板", level: .success)
                }
                .buttonStyle(GeZiSolidButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 680)
        .background(p.appBg)
    }
}

// MARK: - 7. Multi-Account List Sheet

public struct AccountListSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public let panKind: PanKind

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        let list = appState.accounts.filter { $0.panKind == panKind }

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(panKind.displayName) · 已保存账号（\(list.count)）")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }

            if list.isEmpty {
                Text("暂无已保存的历史账号。完成登录后会自动记录在此。")
                    .font(.system(size: 12.5))
                    .foregroundColor(p.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(list) { prof in
                            HStack(spacing: 10) {
                                AvatarBadgeView(name: prof.nickname, avatarUrl: prof.avatarUrl, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prof.nickname)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(p.textPrimary)
                                    Text("保存于 \(prof.savedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 11))
                                        .foregroundColor(p.textTertiary)
                                }
                                Spacer()
                                Button("切换使用") {
                                    Task {
                                        await appState.switchAccount(prof)
                                        dismiss()
                                    }
                                }
                                .buttonStyle(GeZiSolidButtonStyle())
                                Button {
                                    appState.deleteAccountProfile(prof)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundColor(p.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(p.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(p.appBg)
    }
}

// MARK: - 8. Xunlei SMS / Password Login Sheet

public struct XunleiAccountLoginSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var mode: Int = 0 // 0 = SMS, 1 = Password
    @State private var mobile: String = ""
    @State private var smsCode: String = ""
    @State private var account: String = ""
    @State private var password: String = ""
    @State private var isBusy: Bool = false
    @State private var message: String = ""
    @State private var isError: Bool = false
    @State private var loginService = XunleiLoginService()

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(alignment: .leading, spacing: 14) {
            Text("迅雷云盘 · 账号登录")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(p.textPrimary)

            Picker("", selection: $mode) {
                Text("手机短信登录").tag(0)
                Text("账号密码登录").tag(1)
            }
            .pickerStyle(.segmented)

            if mode == 0 {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("11 位手机号", text: $mobile)
                            .textFieldStyle(.roundedBorder)
                        Button("发送验证码") { sendSms() }
                            .buttonStyle(GeZiSecondaryButtonStyle())
                            .disabled(isBusy)
                    }
                    TextField("输入短信验证码", text: $smsCode)
                        .textFieldStyle(.roundedBorder)
                }
            } else {
                VStack(spacing: 10) {
                    TextField("迅雷手机号 / 用户名 / 邮箱", text: $account)
                        .textFieldStyle(.roundedBorder)
                    SecureField("登录密码", text: $password)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundColor(isError ? p.danger : p.success)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                Button(isBusy ? "登录中…" : "登录") { submitLogin() }
                    .buttonStyle(GeZiSolidButtonStyle())
                    .disabled(isBusy)
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(p.appBg)
    }

    private func sendSms() {
        isBusy = true
        isError = false
        message = "正在发送短信验证码…"
        Task {
            let ok = await loginService.sendSms(mobile: mobile)
            await MainActor.run {
                isBusy = false
                if ok {
                    isError = false
                    message = "短信已发送，请注意查收"
                } else {
                    isError = true
                    message = loginService.lastError
                }
            }
        }
    }

    private func submitLogin() {
        isBusy = true
        isError = false
        message = "正在验证登录…"
        Task {
            let result: XunleiLoginService.LoginResult?
            if mode == 0 {
                result = await loginService.verifySms(code: smsCode)
            } else {
                result = await loginService.loginWithPassword(userName: account, password: password)
            }
            await MainActor.run {
                isBusy = false
                if let res = result, res.ok {
                    appState.settings.xunleiPanToken = res.accessToken
                    appState.settings.xunleiRefreshToken = res.refreshToken
                    appState.settings.xunleiWebDeviceId = loginService.deviceId
                    appState.invalidateProvider(for: .xunlei)
                    Task { await appState.validateAccount(for: .xunlei) }
                    appState.showToast("迅雷云盘登录成功", level: .success)
                    dismiss()
                } else {
                    isError = true
                    message = loginService.lastError.isEmpty ? "登录失败，请检查输入信息" : loginService.lastError
                }
            }
        }
    }
}

// MARK: - 9. Update Prompt Sheet

public struct UpdatePromptSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        if let rel = appState.latestRelease {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("发现新版本 \(rel.tagName)")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(p.textPrimary)
                        Text("当前版本 v\(GitHubReleaseChecker.currentVersion.description)")
                            .font(.system(size: 12))
                            .foregroundColor(p.textSecondary)
                    }
                    Spacer()
                }

                ScrollView {
                    Text(rel.body.isEmpty ? "请点击下方按钮前往 GitHub Releases 查看完整更新说明。" : rel.body)
                        .font(.system(size: 12.5))
                        .foregroundColor(p.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 200)
                .background(p.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))

                HStack {
                    Button("忽略此版本") {
                        appState.settings.ignoredVersionTag = rel.tagName
                        appState.hasUnseenUpdate = false
                        dismiss()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(p.textTertiary)

                    Spacer()

                    Button("稍后再说") { dismiss() }
                        .buttonStyle(GeZiSecondaryButtonStyle())

                    Button("前往下载") {
                        let target = rel.assetUrl.isEmpty ? rel.htmlUrl : rel.assetUrl
                        if let url = URL(string: target) {
                            NSWorkspace.shared.open(url)
                        }
                        dismiss()
                    }
                    .buttonStyle(GeZiSolidButtonStyle())
                }
            }
            .padding(20)
            .frame(width: 520)
            .background(p.appBg)
        } else {
            EmptyView()
        }
    }
}

// MARK: - 10. Completed History Sheet

public struct CompletedHistorySheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("已完成下载记录（\(appState.completedRecords.count)）")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                if !appState.completedRecords.isEmpty {
                    Button("清空记录") {
                        appState.completedRecords.removeAll()
                        CompletedStore.save([])
                    }
                    .buttonStyle(GeZiSecondaryButtonStyle())
                }
                Button("关闭") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }

            if appState.completedRecords.isEmpty {
                Text("暂无已完成下载记录。")
                    .font(.system(size: 12.5))
                    .foregroundColor(p.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(appState.completedRecords) { rec in
                            HStack(spacing: 10) {
                                PanBadgeView(kind: rec.panKind)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.fileName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(p.textPrimary)
                                        .lineLimit(1)
                                    let completedSummary = "\(FormatUtil.size(rec.totalBytes)) · 峰值 \(FormatUtil.speed(Double(rec.peakBps))) · \(rec.completedAt.formatted(date: .abbreviated, time: .shortened))"
                                    Text(completedSummary)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(p.textTertiary)
                                }
                                Spacer()
                                Button("Finder") {
                                    PlayerLocator.revealInFinder(rec.destinationPath)
                                }
                                .buttonStyle(GeZiSecondaryButtonStyle())
                            }
                            .padding(10)
                            .background(p.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.border, lineWidth: 1))
                        }
                    }
                }
                .frame(maxHeight: 340)
            }
        }
        .padding(20)
        .frame(width: 600)
        .background(p.appBg)
    }
}

// MARK: - 11. Legal Document Viewer Sheet

public struct LegalTextSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    public let title: String
    public let content: String

    public var body: some View {
        let p = GeZiPalette.for(scheme)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(p.textPrimary)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(GeZiSecondaryButtonStyle())
            }

            ScrollView {
                Text(content)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(p.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(p.borderStrong, lineWidth: 1))
        }
        .padding(20)
        .frame(width: 720, height: 540)
        .background(p.appBg)
    }
}
