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
import SwiftUI
import AppKit
import Combine
import GeZiCore
import GeZiProviders
import GeZiDownloadEngine

public enum NavTab: Int, CaseIterable, Identifiable {
    case download = 0
    case tasks = 1
    case settings = 2
    case login = 3
    case about = 4

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .download: return "下载"
        case .tasks: return "任务"
        case .settings: return "设置"
        case .login: return "登录"
        case .about: return "关于"
        }
    }
    public var iconName: String {
        switch self {
        case .download: return "arrow.down.circle"
        case .tasks: return "bolt.horizontal.circle"
        case .settings: return "gearshape"
        case .login: return "person.crop.circle"
        case .about: return "questionmark.circle"
        }
    }
}

public enum BrowseMode: Int, CaseIterable {
    case shareLink = 0
    case myDrive = 1
}

public enum TaskFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case active = "进行中"
    case failed = "失败"
    case completed = "已完成"
    public var id: String { rawValue }
}

public struct AccountStatus: Equatable {
    public var isLoggedIn: Bool = false
    public var isValidating: Bool = false
    public var nickname: String = ""
    public var avatarUrl: String = ""
    public var space: PanSpaceInfo = PanSpaceInfo()
    public var errorText: String = ""
}

public struct BreadcrumbItem: Identifiable, Equatable {
    public let id: String
    public let name: String
}

public struct ToastMessage: Equatable {
    public enum Level { case info, success, warning, error }
    public let id = UUID()
    public let text: String
    public let level: Level
}

@MainActor
public final class AppState: ObservableObject {
    // Navigation & overlays
    @Published public var selectedTab: NavTab = .download
    @Published public var browseMode: BrowseMode = .shareLink
    @Published public var browsePan: PanKind = .quark
    @Published public var taskFilter: TaskFilter = .all
    @Published public var showHistoryDrawer: Bool = false
    @Published public var showFavoritesDrawer: Bool = false
    @Published public var showPendingSheet: Bool = false
    @Published public var showCompletedSheet: Bool = false
    @Published public var showLogDrawer: Bool = false
    @Published public var showUpdateSheet: Bool = false
    @Published public var latestRelease: GitHubRelease? = nil
    @Published public var hasUnseenUpdate: Bool = false
    @Published public var toast: ToastMessage? = nil

    // Settings & persisted collections
    @Published public var settings: AppSettings {
        didSet {
            NetworkProxyOptions.useSystemProxy = settings.useSystemProxy
            settings.save()
            Task { await scheduler.updateMaxConcurrentTasks(settings.concurrentTasks) }
        }
    }
    @Published public var accounts: [AccountProfile] = []
    @Published public var accountStatus: [PanKind: AccountStatus] = [:]
    @Published public var history: [HistoryEntry] = []
    @Published public var favorites: [FavoriteItem] = []
    @Published public var pendingRecords: [PendingTaskRecord] = []
    @Published public var completedRecords: [CompletedRecord] = []
    @Published public var advisorSamples: [AdvisorSample] = []
    @Published public var logs: [LogEntry] = []

    // Share link parser & file browser state
    @Published public var shareUrlInput: String = ""
    @Published public var sharePasscodeInput: String = ""
    @Published public var activeShareRef: PanShareRef? = nil
    @Published public var currentEntries: [PanFileEntry] = []
    @Published public var selectedEntryIds: Set<String> = []
    @Published public var breadcrumbs: [BreadcrumbItem] = []
    @Published public var isLoadingEntries: Bool = false
    @Published public var browserError: String = ""

    // Active tasks
    @Published public var tasks: [DownloadTaskItem] = []

    // Export modal payload
    @Published public var exportModalItems: [LinkExporter.Item] = []
    @Published public var exportModalPan: PanKind = .quark
    @Published public var showExportSheet: Bool = false

    // Platform & engine services
    private let scheduler: DownloadScheduler
    private let sleepGuard = SleepGuard()
    public let trayManager = TrayManager()
    public let miniWindow = MiniWindowController()

    private var clipboardTimer: Timer?
    private var lastClipboardChangeCount: Int = NSPasteboard.general.changeCount
    private var toastDismissTask: Task<Void, Never>?
    private var cachedProviders: [PanKind: PanProvider] = [:]
    private var dirCache: [String: [PanFileEntry]] = [:]

    public init() {
        let loaded = AppSettings.load()
        self.settings = loaded
        self.browsePan = PanKind.from(raw: loaded.lastBrowsePanRaw)
        self.scheduler = DownloadScheduler(maxConcurrentTasks: loaded.concurrentTasks)
        NetworkProxyOptions.useSystemProxy = loaded.useSystemProxy

        self.accounts = AccountStore.load()
        self.history = HistoryStore.load()
        self.favorites = FavoriteStore.load()
        self.pendingRecords = PendingStore.load()
        self.completedRecords = CompletedStore.load()
        self.advisorSamples = AdvisorStore.load()

        for kind in PanKind.allCases {
            accountStatus[kind] = AccountStatus()
        }

        appendLog("GeZi for macOS v\(GitHubReleaseChecker.currentVersion) 已启动（磁盘介质：\(DiskMedia.detect(forPath: loaded.downloadDir).rawValue)）")

        startClipboardMonitor()

        Task {
            await validateAllConfiguredAccounts()
            if !self.pendingRecords.isEmpty {
                self.showPendingSheet = true
            }
            await self.checkForUpdates(manual: false)
        }
    }

    // MARK: - Computed Metrics

    public var activeDownloadCount: Int {
        tasks.filter { $0.state == .downloading || $0.state == .preparing || $0.state == .queued }.count
    }

    public var totalSpeedBps: Double {
        tasks.filter { $0.state == .downloading }.reduce(0) { $0 + $1.speedBps }
    }

    public var overallActiveProgress: Double {
        let active = tasks.filter { $0.state == .downloading || $0.state == .preparing }
        guard !active.isEmpty else { return 0 }
        let sum = active.reduce(0.0) { $0 + $1.progressFraction }
        return sum / Double(active.count)
    }

    public var filteredTasks: [DownloadTaskItem] {
        switch taskFilter {
        case .all: return tasks
        case .active: return tasks.filter { [.queued, .preparing, .downloading, .paused].contains($0.state) }
        case .failed: return tasks.filter { $0.state == .failed }
        case .completed: return tasks.filter { $0.state == .completed }
        }
    }

    public func advisorVerdict(for kind: PanKind) -> AdvisorVerdict {
        AdvisorEngine.adviseFor(samples: advisorSamples, panKind: kind)
    }

    public var currentDiskMedia: DiskMediaKind {
        DiskMedia.detect(forPath: settings.downloadDir)
    }

    // MARK: - Toast & Logging

    public func showToast(_ text: String, level: ToastMessage.Level = .info) {
        toast = ToastMessage(text: text, level: level)
        toastDismissTask?.cancel()
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }

    public func appendLog(_ raw: String) {
        let safe = LogRedactor.redact(raw)
        if var last = logs.last, last.message == safe {
            last.repeatCount += 1
            logs[logs.count - 1] = last
        } else {
            logs.append(LogEntry(timestamp: Date(), message: safe))
            if logs.count > 1000 {
                logs.removeFirst(logs.count - 1000)
            }
        }
    }

    // MARK: - Provider Factory & Credentials

    public func invalidateProvider(for kind: PanKind) {
        cachedProviders.removeValue(forKey: kind)
        // Clear directory cache for this pan only
        let prefix = "\(kind.keyName):"
        dirCache = dirCache.filter { !$0.key.hasPrefix(prefix) }
    }

    public func makeProvider(for kind: PanKind) -> PanProvider {
        if let existing = cachedProviders[kind] {
            return existing
        }
        let provider: PanProvider
        switch kind {
        case .quark:
            let q = QuarkClient(cookie: settings.quarkCookie, kind: .quark)
            q.onCookieChanged = { [weak self] newCookie in
                Task { @MainActor in
                    self?.settings.quarkCookie = newCookie
                    self?.appendLog("[夸克] 已自动续期会话 Cookie")
                }
            }
            provider = q

        case .uc:
            provider = UcDriveClient(cookie: settings.ucCookie)

        case .aliyun:
            let ali = AliyunClient(
                refreshToken: settings.aliyunRefreshToken,
                accessToken: settings.aliyunAccessToken,
                deviceId: settings.aliyunDeviceId,
                devicePrivateKey: settings.aliyunDevicePrivateKey
            )
            ali.onTokenRotated = { [weak self] newRt, devId, privKey in
                Task { @MainActor in
                    guard let self else { return }
                    if !newRt.isEmpty { self.settings.aliyunRefreshToken = newRt }
                    if !devId.isEmpty { self.settings.aliyunDeviceId = devId }
                    if !privKey.isEmpty { self.settings.aliyunDevicePrivateKey = privKey }
                }
            }
            provider = ali

        case .xunlei:
            let xl = XunleiClient(
                panToken: settings.xunleiPanToken,
                captchaToken: settings.xunleiCaptchaToken,
                deviceId: settings.xunleiWebDeviceId
            )
            xl.captchaRefresher = { [weak self] clientId in
                let res = await XunleiWebCaptchaFetcher.shared.fetch(clientId: clientId)
                if let dev = res.deviceId, !dev.isEmpty {
                    await MainActor.run {
                        self?.settings.xunleiWebDeviceId = dev
                        if let cap = res.captcha, !cap.isEmpty {
                            self?.settings.xunleiCaptchaToken = cap
                        }
                    }
                }
                return res
            }
            provider = xl
        }
        cachedProviders[kind] = provider
        return provider
    }

    public func validateAllConfiguredAccounts() async {
        for kind in PanKind.allCases where settings.hasCredential(for: kind) {
            await validateAccount(for: kind)
        }
    }

    public func validateAccount(for kind: PanKind) async {
        guard settings.hasCredential(for: kind) else {
            accountStatus[kind] = AccountStatus(isLoggedIn: false)
            return
        }
        var st = accountStatus[kind] ?? AccountStatus()
        st.isValidating = true
        st.errorText = ""
        accountStatus[kind] = st

        let provider = makeProvider(for: kind)
        var (ok, nick) = await provider.validate()

        // Automatic silent token refresh for Xunlei on expiry
        if !ok && kind == .xunlei {
            if await trySilentRenewXunlei() {
                invalidateProvider(for: .xunlei)
                let renewed = makeProvider(for: .xunlei)
                (ok, nick) = await renewed.validate()
            }
        }

        let space = ok ? await provider.getSpace() : PanSpaceInfo()
        let finalProvider = makeProvider(for: kind)
        accountStatus[kind] = AccountStatus(
            isLoggedIn: ok,
            isValidating: false,
            nickname: ok ? (nick.isEmpty ? finalProvider.accountName : nick) : "",
            avatarUrl: ok ? finalProvider.avatarUrl : "",
            space: space,
            errorText: ok ? "" : (finalProvider.lastError.isEmpty ? "登录态已过期，请重新登录" : finalProvider.lastError)
        )

        if ok {
            saveOrUpdateAccountProfile(kind: kind, nickname: nick, avatarUrl: finalProvider.avatarUrl)
            appendLog("[账号] \(kind.displayName) 登录有效：\(nick)")
        } else {
            appendLog("[账号] \(kind.displayName) 校验未通过：\(accountStatus[kind]?.errorText ?? "")")
        }
    }

    private func trySilentRenewXunlei() async -> Bool {
        let svc = XunleiLoginService(deviceId: settings.xunleiWebDeviceId)
        if !settings.xunleiWebRefreshToken.isEmpty,
           let res = await svc.refreshWebToken(settings.xunleiWebRefreshToken, webDeviceId: settings.xunleiWebDeviceId),
           res.ok {
            settings.xunleiPanToken = res.accessToken
            settings.xunleiWebRefreshToken = res.refreshToken
            appendLog("[迅雷] 已自动续期网页访问令牌")
            return true
        }
        if !settings.xunleiRefreshToken.isEmpty,
           let res = await svc.refreshAppToken(settings.xunleiRefreshToken),
           res.ok {
            settings.xunleiPanToken = res.accessToken
            settings.xunleiRefreshToken = res.refreshToken
            appendLog("[迅雷] 已自动续期客户端访问令牌")
            return true
        }
        return false
    }

    /// Applies a newly captured credential (from QR login, WKWebView login, or manual paste).
    public func applyCredential(_ raw: String, for kind: PanKind) async {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        switch kind {
        case .quark:
            settings.quarkCookie = CookieText.normalize(cleaned)
        case .uc:
            settings.ucCookie = CookieText.normalize(cleaned)
        case .aliyun:
            if cleaned.hasPrefix("at:") {
                settings.aliyunAccessToken = String(cleaned.dropFirst(3))
                settings.aliyunRefreshToken = ""
            } else if cleaned.hasPrefix("rt:") {
                settings.aliyunRefreshToken = String(cleaned.dropFirst(3))
                settings.aliyunAccessToken = ""
            } else {
                settings.aliyunRefreshToken = cleaned
                settings.aliyunAccessToken = ""
            }
        case .xunlei:
            if let rec = XunleiProtocol.parseRecord(cleaned) {
                settings.xunleiPanToken = rec.accessToken
                if !rec.refreshToken.isEmpty { settings.xunleiWebRefreshToken = rec.refreshToken }
                if !rec.sub.isEmpty { settings.xunleiWebSub = rec.sub }
                if !rec.deviceId.isEmpty { settings.xunleiWebDeviceId = rec.deviceId }
                if !rec.captchaToken.isEmpty { settings.xunleiCaptchaToken = rec.captchaToken }
            } else {
                settings.xunleiPanToken = cleaned
            }
        }

        invalidateProvider(for: kind)
        await validateAccount(for: kind)
        if accountStatus[kind]?.isLoggedIn == true {
            showToast("\(kind.displayName)登录成功：\(accountStatus[kind]?.nickname ?? "")", level: .success)
        } else {
            showToast("\(kind.displayName)凭证已保存，但校验未通过", level: .warning)
        }
    }

    public func logout(kind: PanKind) {
        switch kind {
        case .quark:
            settings.quarkCookie = ""
        case .uc:
            settings.ucCookie = ""
        case .aliyun:
            settings.aliyunRefreshToken = ""
            settings.aliyunAccessToken = ""
            settings.aliyunDeviceId = ""
            settings.aliyunDevicePrivateKey = ""
        case .xunlei:
            settings.xunleiPanToken = ""
            settings.xunleiRefreshToken = ""
            settings.xunleiWebRefreshToken = ""
            settings.xunleiWebSub = ""
            settings.xunleiWebDeviceId = ""
            settings.xunleiCaptchaToken = ""
        }
        invalidateProvider(for: kind)
        accountStatus[kind] = AccountStatus(isLoggedIn: false)
        showToast("已退出\(kind.displayName)账号", level: .info)
        appendLog("[账号] 已退出 \(kind.displayName)")
    }

    private func saveOrUpdateAccountProfile(kind: PanKind, nickname: String, avatarUrl: String) {
        let cred: String
        var extra = ""
        var dev = ""
        var priv = ""
        switch kind {
        case .quark: cred = settings.quarkCookie
        case .uc: cred = settings.ucCookie
        case .aliyun:
            cred = settings.aliyunRefreshToken.isEmpty ? ("at:" + settings.aliyunAccessToken) : ("rt:" + settings.aliyunRefreshToken)
            dev = settings.aliyunDeviceId
            priv = settings.aliyunDevicePrivateKey
        case .xunlei:
            cred = settings.xunleiPanToken
            extra = settings.xunleiWebRefreshToken.isEmpty ? settings.xunleiRefreshToken : settings.xunleiWebRefreshToken
            dev = settings.xunleiWebDeviceId
        }
        guard !cred.isEmpty else { return }

        if let idx = accounts.firstIndex(where: { $0.panKind == kind && $0.nickname == nickname }) {
            accounts[idx].credential = cred
            accounts[idx].extraToken = extra
            accounts[idx].avatarUrl = avatarUrl
            accounts[idx].deviceId = dev
            accounts[idx].devicePrivateKey = priv
            accounts[idx].savedAt = Date()
        } else {
            accounts.insert(AccountProfile(
                panKind: kind,
                nickname: nickname.isEmpty ? "\(kind.displayName)用户" : nickname,
                avatarUrl: avatarUrl,
                credential: cred,
                extraToken: extra,
                deviceId: dev,
                devicePrivateKey: priv
            ), at: 0)
        }
        AccountStore.save(accounts)
    }

    public func switchAccount(_ profile: AccountProfile) async {
        switch profile.panKind {
        case .quark: settings.quarkCookie = profile.credential
        case .uc: settings.ucCookie = profile.credential
        case .aliyun:
            settings.aliyunDeviceId = profile.deviceId
            settings.aliyunDevicePrivateKey = profile.devicePrivateKey
            await applyCredential(profile.credential, for: .aliyun)
            return
        case .xunlei:
            settings.xunleiPanToken = profile.credential
            settings.xunleiWebRefreshToken = profile.extraToken
            settings.xunleiWebDeviceId = profile.deviceId
        }
        invalidateProvider(for: profile.panKind)
        await validateAccount(for: profile.panKind)
        showToast("已切换至 \(profile.nickname)", level: .success)
    }

    public func deleteAccountProfile(_ profile: AccountProfile) {
        accounts.removeAll { $0.id == profile.id }
        AccountStore.save(accounts)
        showToast("已删除账号档案：\(profile.nickname)", level: .info)
    }

    // MARK: - Share Parsing & My Drive Browsing

    public func parseShareInput() async {
        let raw = shareUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            showToast("请先粘贴网盘分享链接或口令", level: .warning)
            return
        }

        isLoadingEntries = true
        browserError = ""

        var ref = PanUrlParser.parse(raw)
        if ref == nil && ShareCommandResolver.looksLikeCommand(raw) {
            appendLog("[解析] 识别为分享口令，正在解析（长度 \(raw.count)）…")
            let cmdRes = await ShareCommandResolver.resolve(raw)
            if cmdRes.success {
                shareUrlInput = cmdRes.url
                if !cmdRes.passcode.isEmpty && sharePasscodeInput.isEmpty {
                    sharePasscodeInput = cmdRes.passcode
                }
                ref = PanUrlParser.parse(cmdRes.url)
            } else {
                isLoadingEntries = false
                browserError = cmdRes.reason
                showToast(cmdRes.reason, level: .error)
                return
            }
        }

        guard var shareRef = ref else {
            isLoadingEntries = false
            browserError = "无法识别该链接，请确认是夸克 / UC / 阿里云盘 / 迅雷云盘的分享链接或口令"
            showToast("无法识别链接格式", level: .error)
            return
        }

        // Sync passcode bidirectionally (input box takes precedence, link passcode backfills empty box)
        let manualPwd = sharePasscodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manualPwd.isEmpty {
            shareRef.passcode = manualPwd
        } else if !shareRef.passcode.isEmpty {
            sharePasscodeInput = shareRef.passcode
        }

        browseMode = .shareLink
        activeShareRef = shareRef
        breadcrumbs = [BreadcrumbItem(id: shareRef.startFid, name: "\(shareRef.kind.shortName)分享根目录")]

        do {
            let provider = makeProvider(for: shareRef.kind)
            let items = try await provider.listShare(shareRef: shareRef, parentFid: shareRef.startFid)
            currentEntries = items
            selectedEntryIds = []
            isLoadingEntries = false

            let title = items.first?.name ?? shareRef.shareId
            recordHistory(shareRef: shareRef, title: title)
            appendLog("[解析] \(shareRef.kind.displayName) 分享解析成功（\(items.count) 项）")
        } catch {
            isLoadingEntries = false
            browserError = error.localizedDescription
            showToast(error.localizedDescription, level: .error)
            appendLog("[解析] 失败：\(error.localizedDescription)")
        }
    }

    public func loadMyDrive(pan: PanKind, parentId: String = "0", folderName: String? = nil, forceRefresh: Bool = false) async {
        browseMode = .myDrive
        browsePan = pan
        settings.lastBrowsePanRaw = pan.rawValue

        guard settings.hasCredential(for: pan) else {
            currentEntries = []
            browserError = "尚未登录\(pan.displayName)，请先前往「登录」页完成登录"
            showToast("请先登录\(pan.displayName)", level: .warning)
            selectedTab = .login
            return
        }

        if parentId == "0" || parentId.isEmpty {
            breadcrumbs = [BreadcrumbItem(id: "0", name: "\(pan.displayName)根目录")]
        } else if let name = folderName {
            breadcrumbs.append(BreadcrumbItem(id: parentId, name: name))
        }

        let cacheKey = "\(pan.keyName):\(settings.accountFingerprint(for: pan)):\(parentId)"
        if !forceRefresh, let cached = dirCache[cacheKey] {
            currentEntries = cached
            selectedEntryIds = []
            browserError = ""
            return
        }

        isLoadingEntries = true
        browserError = ""
        do {
            let provider = makeProvider(for: pan)
            let items = try await provider.listOwnDir(parentId: parentId)
            dirCache[cacheKey] = items
            currentEntries = items
            selectedEntryIds = []
            isLoadingEntries = false
        } catch {
            isLoadingEntries = false
            browserError = error.localizedDescription
            showToast(error.localizedDescription, level: .error)
        }
    }

    public func openFolder(_ entry: PanFileEntry) async {
        guard entry.isDir else { return }
        if browseMode == .shareLink, let shareRef = activeShareRef {
            isLoadingEntries = true
            browserError = ""
            do {
                let provider = makeProvider(for: shareRef.kind)
                let items = try await provider.listShare(shareRef: shareRef, parentFid: entry.fid)
                breadcrumbs.append(BreadcrumbItem(id: entry.fid, name: entry.name))
                currentEntries = items
                selectedEntryIds = []
                isLoadingEntries = false
            } catch {
                isLoadingEntries = false
                browserError = error.localizedDescription
                showToast(error.localizedDescription, level: .error)
            }
        } else {
            await loadMyDrive(pan: browsePan, parentId: entry.fid, folderName: entry.name)
        }
    }

    public func navigateToBreadcrumb(_ crumb: BreadcrumbItem) async {
        guard let idx = breadcrumbs.firstIndex(of: crumb) else { return }
        breadcrumbs = Array(breadcrumbs.prefix(idx + 1))

        if browseMode == .shareLink, let shareRef = activeShareRef {
            isLoadingEntries = true
            do {
                let items = try await makeProvider(for: shareRef.kind).listShare(shareRef: shareRef, parentFid: crumb.id)
                currentEntries = items
                selectedEntryIds = []
                isLoadingEntries = false
            } catch {
                isLoadingEntries = false
                browserError = error.localizedDescription
            }
        } else {
            await loadMyDrive(pan: browsePan, parentId: crumb.id)
        }
    }

    public func deleteOwnFiles(_ entries: [PanFileEntry]) async {
        guard browseMode == .myDrive, !entries.isEmpty else { return }
        let pan = browsePan
        do {
            try await makeProvider(for: pan).deleteFiles(ids: entries.map(\.fid))
            showToast("已删除 \(entries.count) 个项目（已移入网盘回收站）", level: .success)
            let currentParent = breadcrumbs.last?.id ?? "0"
            invalidateProvider(for: pan)
            await loadMyDrive(pan: pan, parentId: currentParent, forceRefresh: true)
            await validateAccount(for: pan) // Refresh capacity
        } catch {
            showToast("删除失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - Download Enqueue & Execution

    public func enqueueDownload(entries: [PanFileEntry], transferFree: Bool = false) async {
        guard !entries.isEmpty else {
            showToast("请先勾选要下载的文件", level: .warning)
            return
        }

        let pan: PanKind = (browseMode == .shareLink) ? (activeShareRef?.kind ?? .quark) : browsePan
        let shareRef: PanShareRef? = (browseMode == .shareLink) ? activeShareRef : nil

        if !settings.hasCredential(for: pan) {
            showToast("请先登录\(pan.displayName)后再下载", level: .warning)
            selectedTab = .login
            return
        }

        // Recursively expand any selected folders
        var flatFiles: [PanFileEntry] = []
        let provider = makeProvider(for: pan)
        do {
            for entry in entries {
                if entry.isDir {
                    try await collectFilesRecursively(
                        provider: provider,
                        shareRef: shareRef,
                        folder: entry,
                        prefix: entry.name,
                        into: &flatFiles
                    )
                } else {
                    var copy = entry
                    copy.relativePath = entry.name
                    flatFiles.append(copy)
                }
            }
        } catch {
            showToast("展开目录失败：\(error.localizedDescription)", level: .error)
            return
        }

        guard !flatFiles.isEmpty else {
            showToast("所选目录中没有可下载的文件", level: .warning)
            return
        }

        // Allocate proportional threads across batch
        let perFileCap = settings.threads(for: pan)
        let panBudget = min(PanConnBudget.budgetFor(pan), settings.speedTier.ceiling)
        let allocations = ThreadAllocator.allocate(
            sizes: flatFiles.map(\.size),
            perFileCap: perFileCap,
            budget: panBudget,
            minPerFile: ThreadAllocator.minPerFile,
            concurrency: settings.concurrentTasks
        )

        var reservedPaths = Set(tasks.map(\.destinationPath))
        let fingerprint = settings.accountFingerprint(for: pan)
        var createdTasks: [DownloadTaskItem] = []

        for (idx, file) in flatFiles.enumerated() {
            let rel = file.relativePath.isEmpty ? file.name : file.relativePath
            let rawDest = PathUtil.safeDestinationPath(baseDir: settings.downloadDir, relativePath: rel)
            let dest = PathUtil.deduplicatePath(rawDest, reserved: reservedPaths)
            reservedPaths.insert(dest)

            let item = DownloadTaskItem(
                panKind: pan,
                accountFingerprint: fingerprint,
                fileEntry: file,
                shareRef: shareRef,
                isTransferFree: transferFree && pan.supportsTransferFree && shareRef != nil,
                destinationPath: dest,
                targetConnections: allocations[idx]
            )
            tasks.insert(item, at: 0)
            createdTasks.append(item)
        }

        selectedTab = .tasks
        showToast("已添加 \(createdTasks.count) 个下载任务", level: .success)

        for item in createdTasks {
            launchTask(item)
        }
    }

    private func collectFilesRecursively(
        provider: PanProvider,
        shareRef: PanShareRef?,
        folder: PanFileEntry,
        prefix: String,
        into out: inout [PanFileEntry]
    ) async throws {
        let children: [PanFileEntry]
        if let shareRef {
            children = try await provider.listShare(shareRef: shareRef, parentFid: folder.fid)
        } else {
            children = try await provider.listOwnDir(parentId: folder.fid)
        }
        for child in children {
            let rel = prefix.isEmpty ? child.name : "\(prefix)/\(child.name)"
            if child.isDir {
                try await collectFilesRecursively(provider: provider, shareRef: shareRef, folder: child, prefix: rel, into: &out)
            } else {
                var copy = child
                copy.relativePath = rel
                out.append(copy)
            }
        }
    }

    public func launchTask(_ item: DownloadTaskItem) {
        item.state = .queued
        item.statusDetail = "排队等待中…"
        updateBackgroundGuards()

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.scheduler.acquireSlot(for: item.id)
            defer {
                Task { await self.scheduler.releaseSlot(for: item.id) }
            }

            if item.state == .cancelled || item.state == .paused { return }
            item.state = .preparing
            item.statusDetail = "正在获取直链…"

            let provider = self.makeProvider(for: item.panKind)
            let link: DownloadLink
            do {
                link = try await self.resolveLink(for: item, provider: provider)
                item.storedId = link.storedId
                if item.totalBytes <= 0 && link.size > 0 {
                    item.totalBytes = link.size
                }
            } catch {
                item.state = .failed
                item.statusDetail = error.localizedDescription
                self.appendLog("[\(item.fileName)] 获取直链失败：\(error.localizedDescription)")
                self.savePendingRecord(for: item)
                self.updateBackgroundGuards()
                return
            }

            // Build exact per-pan download headers (never leak Quark cookies to other CDNs!)
            let headers = self.buildDownloadHeaders(for: item.panKind)
            let sourceKey = "\(item.panKind.keyName):\(item.fileEntry.fid):\(item.totalBytes)"

            let spec = DownloadJobSpec(
                id: item.id,
                panKind: item.panKind,
                fileName: item.fileName,
                destinationPath: item.destinationPath,
                initialUrl: link.downloadUrl,
                expectedSize: item.totalBytes,
                sourceKey: sourceKey,
                headers: headers,
                maxConnections: item.targetConnections,
                hddMaxConnections: self.settings.hddMaxConcurrency,
                strictVerify: self.settings.strictVerify,
                useSystemProxy: self.settings.useSystemProxy,
                expectedMd5: link.md5 ?? item.fileEntry.md5,
                expectedSha1: link.sha1 ?? item.fileEntry.sha1,
                expectedSha256: link.sha256 ?? item.fileEntry.sha256
            )

            let downloader = FusionDownloader(
                spec: spec,
                refreshLink: { [weak self] in
                    guard let self else { throw PanApiError("应用已关闭") }
                    let freshProvider = await MainActor.run { self.makeProvider(for: item.panKind) }
                    let freshLink = try await self.resolveLink(for: item, provider: freshProvider)
                    await MainActor.run {
                        if let sid = freshLink.storedId, !sid.isEmpty { item.storedId = sid }
                    }
                    return freshLink.downloadUrl
                },
                onProgress: { [weak self, weak item] snap in
                    Task { @MainActor in
                        guard let self, let item else { return }
                        item.downloadedBytes = snap.downloadedBytes
                        if snap.totalBytes > 0 { item.totalBytes = snap.totalBytes }
                        item.speedBps = snap.speedBps
                        item.peakSpeedBps = snap.peakSpeedBps
                        item.activeConnections = snap.activeConnections
                        item.targetConnections = snap.targetConnections
                        item.laneProgress = snap.laneProgress
                        self.trayManager.updateTitle(activeCount: self.activeDownloadCount, totalSpeedBps: self.totalSpeedBps)
                    }
                },
                onLog: { [weak self] msg in
                    Task { @MainActor in self?.appendLog(msg) }
                }
            )

            item.activeDownloader = downloader
            item.state = .downloading
            item.statusDetail = ""
            self.updateBackgroundGuards()

            let outcome = await downloader.run()
            item.activeDownloader = nil
            item.speedBps = 0
            item.activeConnections = 0

            switch outcome {
            case .completed(let total, let peak, let verifyDetail):
                item.downloadedBytes = total
                item.totalBytes = total
                item.peakSpeedBps = max(item.peakSpeedBps, peak)
                item.state = .completed
                item.statusDetail = verifyDetail
                self.removePendingRecord(forPath: item.destinationPath)
                self.recordCompleted(item)
                self.recordAdvisorSample(pan: item.panKind, threads: item.targetConnections, peakBps: item.peakSpeedBps, stalled: false, completed: true)
                await self.cleanupTempTransferIfNeeded(item: item)

            case .paused(let downloaded, let total):
                item.downloadedBytes = downloaded
                if total > 0 { item.totalBytes = total }
                item.state = .paused
                item.statusDetail = "已暂停（进度已保存）"
                self.savePendingRecord(for: item)

            case .cancelled:
                item.state = .cancelled
                item.statusDetail = "已取消并清理本地残留"
                self.removePendingRecord(forPath: item.destinationPath)
                await self.cleanupTempTransferIfNeeded(item: item)

            case .failed(let reason, let stalled):
                item.state = .failed
                item.statusDetail = reason
                self.savePendingRecord(for: item)
                self.recordAdvisorSample(pan: item.panKind, threads: item.targetConnections, peakBps: item.peakSpeedBps, stalled: stalled, completed: false)
                await self.cleanupTempTransferIfNeeded(item: item)
            }

            self.updateBackgroundGuards()
        }
    }

    private func resolveLink(for item: DownloadTaskItem, provider: PanProvider) async throws -> DownloadLink {
        let links: [DownloadLink]
        if let shareRef = item.shareRef {
            links = try await provider.getShareDownloadLinks(
                shareRef: shareRef,
                files: [item.fileEntry],
                transferFree: item.isTransferFree
            )
        } else {
            links = try await provider.getOwnDownloadLinks(files: [item.fileEntry])
        }
        guard let first = links.first, !first.downloadUrl.isEmpty else {
            throw PanApiError("未返回有效下载直链")
        }
        return first
    }

    private func buildDownloadHeaders(for kind: PanKind) -> [String: String] {
        let profile = PanClientProfile.for(kind)
        var hdrs: [String: String] = [
            "User-Agent": profile.downloadUserAgent,
            "Referer": profile.referer,
            "Origin": profile.origin,
        ]
        profile.applyHeaders(to: &hdrs)
        // Only attach cookies for Quark / UC; signed CDN URLs for Aliyun / Xunlei must NOT receive cookies!
        if kind == .quark && !settings.quarkCookie.isEmpty {
            hdrs["Cookie"] = settings.quarkCookie
        } else if kind == .uc && !settings.ucCookie.isEmpty {
            hdrs["Cookie"] = settings.ucCookie
        }
        return hdrs
    }

    private func cleanupTempTransferIfNeeded(item: DownloadTaskItem) async {
        guard settings.autoCleanTransfer, let sid = item.storedId, !sid.isEmpty else { return }
        item.storedId = nil
        await makeProvider(for: item.panKind).cleanupStored(ids: [sid])
        appendLog("[\(item.fileName)] 已清理云盘临时转存副本")
    }

    // MARK: - Task Controls

    public func pauseTask(_ item: DownloadTaskItem) {
        item.activeDownloader?.pause()
        if item.state == .queued {
            item.state = .paused
            item.statusDetail = "已暂停"
            savePendingRecord(for: item)
        }
    }

    public func resumeTask(_ item: DownloadTaskItem) {
        guard item.state == .paused || item.state == .failed else { return }
        launchTask(item)
    }

    public func cancelTask(_ item: DownloadTaskItem) {
        if let dl = item.activeDownloader {
            dl.cancel()
        } else {
            item.state = .cancelled
            FileResumeStore.clear(for: item.destinationPath)
            try? FileManager.default.removeItem(atPath: item.destinationPath)
            removePendingRecord(forPath: item.destinationPath)
        }
        tasks.removeAll { $0.id == item.id }
        updateBackgroundGuards()
    }

    public func removeTaskRow(_ item: DownloadTaskItem) {
        if item.state == .downloading || item.state == .preparing {
            item.activeDownloader?.cancel()
        }
        tasks.removeAll { $0.id == item.id }
        updateBackgroundGuards()
    }

    public func clearCompletedTasks() {
        tasks.removeAll { $0.state == .completed }
    }

    public func togglePauseResumeAll() {
        let running = tasks.filter { $0.state == .downloading || $0.state == .preparing || $0.state == .queued }
        if !running.isEmpty {
            for t in running { pauseTask(t) }
            showToast("已暂停全部任务", level: .info)
        } else {
            let paused = tasks.filter { $0.state == .paused }
            for t in paused { resumeTask(t) }
            if !paused.isEmpty { showToast("已恢复 \(paused.count) 个任务", level: .info) }
        }
    }

    // MARK: - Export Direct Links

    public func exportDirectLinks(for entries: [PanFileEntry], transferFree: Bool = true) async {
        let files = entries.filter { !$0.isDir }
        guard !files.isEmpty else {
            showToast("请选择文件（不支持直接导出文件夹直链）", level: .warning)
            return
        }
        let pan: PanKind = (browseMode == .shareLink) ? (activeShareRef?.kind ?? .quark) : browsePan
        guard settings.hasCredential(for: pan) else {
            showToast("请先登录\(pan.displayName)", level: .warning)
            selectedTab = .login
            return
        }

        showToast("正在提取直链…", level: .info)
        let provider = makeProvider(for: pan)
        do {
            let links: [DownloadLink]
            if browseMode == .shareLink, let ref = activeShareRef {
                links = try await provider.getShareDownloadLinks(shareRef: ref, files: files, transferFree: transferFree && pan.supportsTransferFree)
            } else {
                links = try await provider.getOwnDownloadLinks(files: files)
            }
            exportModalPan = pan
            exportModalItems = links.map { LinkExporter.Item(url: $0.downloadUrl, outputPath: $0.name) }
            showExportSheet = true
        } catch {
            showToast("提取直链失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - Pending Resume Tasks

    private func savePendingRecord(for item: DownloadTaskItem) {
        let rec = item.toPendingRecord()
        if let idx = pendingRecords.firstIndex(where: { $0.destinationPath == rec.destinationPath }) {
            pendingRecords[idx] = rec
        } else {
            pendingRecords.insert(rec, at: 0)
        }
        PendingStore.save(pendingRecords)
    }

    private func removePendingRecord(forPath path: String) {
        pendingRecords.removeAll { $0.destinationPath == path }
        PendingStore.save(pendingRecords)
    }

    public func resumePendingRecords(_ selected: [PendingTaskRecord]) {
        var started = 0
        for rec in selected {
            let currentFp = settings.accountFingerprint(for: rec.panKind)
            if !rec.accountFingerprint.isEmpty && !currentFp.isEmpty && rec.accountFingerprint != currentFp {
                appendLog("[\(rec.fileName)] 跳过续传：当前登录的\(rec.panKind.displayName)账号与原任务不一致")
                continue
            }
            let item = DownloadTaskItem(
                panKind: rec.panKind,
                accountFingerprint: rec.accountFingerprint,
                fileEntry: rec.fileEntry,
                shareRef: rec.shareRef,
                isTransferFree: rec.isTransferFree,
                destinationPath: rec.destinationPath,
                targetConnections: settings.threads(for: rec.panKind)
            )
            item.downloadedBytes = rec.downloadedBytes
            item.totalBytes = rec.totalBytes
            tasks.insert(item, at: 0)
            removePendingRecord(forPath: rec.destinationPath)
            launchTask(item)
            started += 1
        }
        selectedTab = .tasks
        showToast("已恢复 \(started) 个未完成任务", level: .success)
    }

    public func discardPendingRecords(_ selected: [PendingTaskRecord]) {
        for rec in selected {
            FileResumeStore.clear(for: rec.destinationPath)
            try? FileManager.default.removeItem(atPath: rec.destinationPath)
            removePendingRecord(forPath: rec.destinationPath)
        }
        showToast("已丢弃并清理 \(selected.count) 个未完成任务", level: .info)
    }

    // MARK: - History & Favorites (with Inline Rename & Validity Probing)

    private func recordHistory(shareRef: PanShareRef, title: String) {
        history.removeAll { $0.shareRef.kind == shareRef.kind && $0.shareRef.shareId == shareRef.shareId }
        var entry = HistoryEntry(shareRef: shareRef, title: title)
        entry.probeStatus = .alive
        entry.probeCheckedAt = Date()
        history.insert(entry, at: 0)
        HistoryStore.save(history)
    }

    public func renameHistory(_ id: UUID, to newTitle: String) {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = history.firstIndex(where: { $0.id == id }) else { return }
        history[idx].title = t
        HistoryStore.save(history)
    }

    public func deleteHistory(_ id: UUID) {
        history.removeAll { $0.id == id }
        HistoryStore.save(history)
    }

    public func addFavorite(title: String, shareRef: PanShareRef, entry: PanFileEntry? = nil) {
        if favorites.count >= FavoriteStore.maxItems {
            showToast("收藏夹已满（最多 \(FavoriteStore.maxItems) 条）", level: .warning)
            return
        }
        let item = FavoriteItem(title: title, shareRef: shareRef, targetEntry: entry)
        favorites.insert(item, at: 0)
        FavoriteStore.save(favorites)
        showToast("已收藏：\(title)", level: .success)
    }

    public func renameFavorite(_ id: UUID, to newTitle: String) {
        let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[idx].title = t
        FavoriteStore.save(favorites)
    }

    public func deleteFavorite(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        FavoriteStore.save(favorites)
    }

    /// Probes all history & favorite share links (1-hour disk-cached TTL; network failures never mark invalid).
    public func probeHistoryAndFavorites() async {
        let now = Date()
        for i in history.indices {
            if let last = history[i].probeCheckedAt, now.timeIntervalSince(last) < 3600 { continue }
            let res = await makeProvider(for: history[i].shareRef.kind).probeShare(shareRef: history[i].shareRef)
            if res.status != .unknown {
                history[i].probeStatus = res.status
                history[i].probeCheckedAt = now
            }
        }
        HistoryStore.save(history)

        for i in favorites.indices {
            if let last = favorites[i].probeCheckedAt, now.timeIntervalSince(last) < 3600 { continue }
            let res = await makeProvider(for: favorites[i].shareRef.kind).probeShare(shareRef: favorites[i].shareRef)
            if res.status != .unknown {
                favorites[i].probeStatus = res.status
                favorites[i].probeCheckedAt = now
            }
        }
        FavoriteStore.save(favorites)
    }

    // MARK: - Completed, Advisor, Updates, Clipboard & Sleep

    private func recordCompleted(_ item: DownloadTaskItem) {
        completedRecords.insert(CompletedRecord(
            panKind: item.panKind,
            fileName: item.fileName,
            destinationPath: item.destinationPath,
            totalBytes: item.totalBytes,
            peakBps: item.peakSpeedBps
        ), at: 0)
        CompletedStore.save(completedRecords)
    }

    private func recordAdvisorSample(pan: PanKind, threads: Int, peakBps: Int64, stalled: Bool, completed: Bool) {
        advisorSamples.append(AdvisorSample(
            panKind: pan,
            threads: threads,
            peakBps: peakBps,
            stalled: stalled,
            completed: completed
        ))
        AdvisorStore.save(advisorSamples)
    }

    public func checkForUpdates(manual: Bool) async {
        if !manual, let last = settings.lastUpdateCheckAt, Date().timeIntervalSince(last) < 3600 {
            if let cached = UpdateVersion.parse(settings.cachedLatestTag), cached > GitHubReleaseChecker.currentVersion {
                hasUnseenUpdate = (settings.ignoredVersionTag != settings.cachedLatestTag)
            }
            return
        }

        let checker = GitHubReleaseChecker()
        guard let rel = await checker.findLatest() else {
            if manual { showToast("检查更新失败，请稍后重试或前往 GitHub Releases 查看", level: .warning) }
            return
        }

        settings.lastUpdateCheckAt = Date()
        settings.cachedLatestTag = rel.tagName
        latestRelease = rel

        if rel.version > GitHubReleaseChecker.currentVersion {
            hasUnseenUpdate = true
            if manual || settings.ignoredVersionTag != rel.tagName {
                showUpdateSheet = true
            }
        } else if manual {
            hasUnseenUpdate = false
            showToast("当前已是最新版本 v\(GitHubReleaseChecker.currentVersion)", level: .success)
        }
    }

    private func updateBackgroundGuards() {
        let active = activeDownloadCount
        sleepGuard.setActive(settings.preventSleepWhileDownloading && active > 0)
        trayManager.updateTitle(activeCount: active, totalSpeedBps: totalSpeedBps)
    }

    private func startClipboardMonitor() {
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.settings.clipboardMonitor else { return }
                let pb = NSPasteboard.general
                guard pb.changeCount != self.lastClipboardChangeCount else { return }
                self.lastClipboardChangeCount = pb.changeCount
                guard let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !str.isEmpty,
                      str != self.shareUrlInput else { return }
                if let ref = PanUrlParser.parse(str) {
                    self.shareUrlInput = str
                    self.sharePasscodeInput = ref.passcode
                    self.showToast("已识别剪贴板\(ref.kind.displayName)链接，正在解析…", level: .info)
                    await self.parseShareInput()
                }
            }
        }
    }
}
