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
import GeZiCore
import GeZiDownloadEngine

public enum CloseBehavior: String, Codable, CaseIterable, Identifiable {
    case ask = "ask"
    case minimizeToTray = "tray"
    case quit = "quit"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .ask: return "每次询问"
        case .minimizeToTray: return "最小化到菜单栏（后台继续下载）"
        case .quit: return "直接退出"
        }
    }
}

/// Application data directory (`~/Library/Application Support/GeZi`).
public enum AppStorageDir {
    public static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gezi")
        let dir = base.appendingPathComponent("GeZi", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var defaultDownloadDir: String {
        let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        return dl.appendingPathComponent("GeZi", isDirectory: true).path
    }
}

/// User settings persisted atomically as JSON with all credentials encrypted via `SecretProtector`.
public struct AppSettings: Codable, Equatable {
    public var speedTierRaw: Int = SpeedTier.standard.rawValue
    public var threadsQuark: Int = 512
    public var threadsUc: Int = 256
    public var threadsAliyun: Int = 64
    public var threadsXunlei: Int = 16
    public var concurrentTasks: Int = 3
    public var hddMaxConcurrency: Int = 128
    public var useSystemProxy: Bool = false

    public var downloadDir: String = AppStorageDir.defaultDownloadDir
    public var autoCleanTransfer: Bool = true
    public var strictVerify: Bool = false

    public var closeBehavior: CloseBehavior = .minimizeToTray
    public var clipboardMonitor: Bool = true
    public var preventSleepWhileDownloading: Bool = true
    public var themeMode: ThemeMode = .system
    public var customPlayerPath: String = ""

    public var lastBrowsePanRaw: Int = PanKind.quark.rawValue

    // Update cache
    public var lastUpdateCheckAt: Date? = nil
    public var cachedLatestTag: String = ""
    public var ignoredVersionTag: String = ""

    // Credentials (encrypted on disk via SecretProtector, plaintext in memory)
    public var quarkCookie: String = ""
    public var ucCookie: String = ""
    public var aliyunRefreshToken: String = ""
    public var aliyunAccessToken: String = ""
    public var aliyunDeviceId: String = ""
    public var aliyunDevicePrivateKey: String = ""
    public var xunleiPanToken: String = ""
    public var xunleiRefreshToken: String = ""
    public var xunleiWebRefreshToken: String = ""
    public var xunleiWebSub: String = ""
    public var xunleiWebDeviceId: String = ""
    public var xunleiCaptchaToken: String = ""

    public init() {}

    public var speedTier: SpeedTier {
        get { SpeedTier.normalize(speedTierRaw) }
        set {
            speedTierRaw = newValue.rawValue
            threadsQuark = newValue.clamp(threadsQuark)
            threadsUc = newValue.clamp(threadsUc)
            threadsAliyun = newValue.clamp(threadsAliyun)
            threadsXunlei = newValue.clamp(threadsXunlei)
        }
    }

    public func threads(for kind: PanKind) -> Int {
        let raw: Int
        switch kind {
        case .quark: raw = threadsQuark > 0 ? threadsQuark : kind.defaultConcurrency
        case .uc: raw = threadsUc > 0 ? threadsUc : kind.defaultConcurrency
        case .aliyun: raw = threadsAliyun > 0 ? threadsAliyun : kind.defaultConcurrency
        case .xunlei: raw = threadsXunlei > 0 ? threadsXunlei : kind.defaultConcurrency
        }
        return speedTier.clamp(max(1, raw))
    }

    public mutating func setThreads(_ value: Int, for kind: PanKind) {
        let clamped = speedTier.clamp(max(1, value))
        switch kind {
        case .quark: threadsQuark = clamped
        case .uc: threadsUc = clamped
        case .aliyun: threadsAliyun = clamped
        case .xunlei: threadsXunlei = clamped
        }
    }

    public func hasCredential(for kind: PanKind) -> Bool {
        switch kind {
        case .quark: return !quarkCookie.isEmpty
        case .uc: return !ucCookie.isEmpty
        case .aliyun: return !aliyunRefreshToken.isEmpty || !aliyunAccessToken.isEmpty
        case .xunlei: return !xunleiPanToken.isEmpty
        }
    }

    public func accountFingerprint(for kind: PanKind) -> String {
        switch kind {
        case .quark:
            return PathUtil.stableFingerprint(panKind: .quark, accountIdOrDevice: CookieText.value(named: "__pus", in: quarkCookie) ?? String(quarkCookie.prefix(24)))
        case .uc:
            return PathUtil.stableFingerprint(panKind: .uc, accountIdOrDevice: CookieText.value(named: "__pus", in: ucCookie) ?? String(ucCookie.prefix(24)))
        case .aliyun:
            return PathUtil.stableFingerprint(panKind: .aliyun, accountIdOrDevice: aliyunDeviceId.isEmpty ? String(aliyunRefreshToken.prefix(24)) : aliyunDeviceId)
        case .xunlei:
            return PathUtil.stableFingerprint(panKind: .xunlei, accountIdOrDevice: xunleiWebSub.isEmpty ? xunleiWebDeviceId : xunleiWebSub)
        }
    }

    private static var fileURL: URL {
        AppStorageDir.root.appendingPathComponent("settings.json")
    }

    public static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: fileURL),
              var s = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        s.quarkCookie = SecretProtector.unprotect(s.quarkCookie)
        s.ucCookie = SecretProtector.unprotect(s.ucCookie)
        s.aliyunRefreshToken = SecretProtector.unprotect(s.aliyunRefreshToken)
        s.aliyunAccessToken = SecretProtector.unprotect(s.aliyunAccessToken)
        s.aliyunDevicePrivateKey = SecretProtector.unprotect(s.aliyunDevicePrivateKey)
        s.xunleiPanToken = SecretProtector.unprotect(s.xunleiPanToken)
        s.xunleiRefreshToken = SecretProtector.unprotect(s.xunleiRefreshToken)
        s.xunleiWebRefreshToken = SecretProtector.unprotect(s.xunleiWebRefreshToken)
        s.xunleiCaptchaToken = SecretProtector.unprotect(s.xunleiCaptchaToken)
        return s
    }

    public func save() {
        var copy = self
        copy.quarkCookie = SecretProtector.protect(copy.quarkCookie)
        copy.ucCookie = SecretProtector.protect(copy.ucCookie)
        copy.aliyunRefreshToken = SecretProtector.protect(copy.aliyunRefreshToken)
        copy.aliyunAccessToken = SecretProtector.protect(copy.aliyunAccessToken)
        copy.aliyunDevicePrivateKey = SecretProtector.protect(copy.aliyunDevicePrivateKey)
        copy.xunleiPanToken = SecretProtector.protect(copy.xunleiPanToken)
        copy.xunleiRefreshToken = SecretProtector.protect(copy.xunleiRefreshToken)
        copy.xunleiWebRefreshToken = SecretProtector.protect(copy.xunleiWebRefreshToken)
        copy.xunleiCaptchaToken = SecretProtector.protect(copy.xunleiCaptchaToken)
        if let data = try? JSONEncoder().encode(copy) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

/// Multi-account profile isolated per `PanKind`.
public struct AccountProfile: Codable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var panKind: PanKind
    public var nickname: String
    public var avatarUrl: String = ""
    public var credential: String
    public var extraToken: String = ""       // e.g. Aliyun accessToken or Xunlei refreshToken
    public var deviceId: String = ""
    public var devicePrivateKey: String = ""
    public var savedAt: Date = Date()

    public init(
        panKind: PanKind,
        nickname: String,
        avatarUrl: String = "",
        credential: String,
        extraToken: String = "",
        deviceId: String = "",
        devicePrivateKey: String = ""
    ) {
        self.panKind = panKind
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.credential = credential
        self.extraToken = extraToken
        self.deviceId = deviceId
        self.devicePrivateKey = devicePrivateKey
    }
}

public enum AccountStore {
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("accounts.json") }

    public static func load() -> [AccountProfile] {
        guard let data = try? Data(contentsOf: fileURL),
              var list = try? JSONDecoder().decode([AccountProfile].self, from: data) else {
            return []
        }
        for i in list.indices {
            list[i].credential = SecretProtector.unprotect(list[i].credential)
            list[i].extraToken = SecretProtector.unprotect(list[i].extraToken)
            list[i].devicePrivateKey = SecretProtector.unprotect(list[i].devicePrivateKey)
        }
        return list
    }

    public static func save(_ list: [AccountProfile]) {
        var enc = list
        for i in enc.indices {
            enc[i].credential = SecretProtector.protect(enc[i].credential)
            enc[i].extraToken = SecretProtector.protect(enc[i].extraToken)
            enc[i].devicePrivateKey = SecretProtector.protect(enc[i].devicePrivateKey)
        }
        if let data = try? JSONEncoder().encode(enc) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Parse history item with custom inline-editable name and cached validity probe.
public struct HistoryEntry: Codable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var shareRef: PanShareRef
    public var title: String
    public var parsedAt: Date = Date()
    public var probeStatus: ShareProbeStatus = .unknown
    public var probeCheckedAt: Date? = nil

    public init(shareRef: PanShareRef, title: String) {
        self.shareRef = shareRef
        self.title = title
    }
}

public enum HistoryStore {
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("history.json") }

    public static func load() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ list: [HistoryEntry]) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(200))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Favorite share or single file item (up to 200 items, atomic persistence, inline rename, link validity).
public struct FavoriteItem: Codable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var title: String
    public var shareRef: PanShareRef
    public var targetEntry: PanFileEntry? // nil = whole share, non-nil = specific file/folder
    public var createdAt: Date = Date()
    public var probeStatus: ShareProbeStatus = .unknown
    public var probeCheckedAt: Date? = nil

    public init(title: String, shareRef: PanShareRef, targetEntry: PanFileEntry? = nil) {
        self.title = title
        self.shareRef = shareRef
        self.targetEntry = targetEntry
    }
}

public enum FavoriteStore {
    public static let maxItems = 200
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("favorites.json") }

    public static func load() -> [FavoriteItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([FavoriteItem].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ list: [FavoriteItem]) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(maxItems))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Persisted unfinished download task for cross-session resume dialog & "未完成" badge.
public struct PendingTaskRecord: Codable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var panKind: PanKind
    public var accountFingerprint: String
    public var fileName: String
    public var destinationPath: String
    public var fileEntry: PanFileEntry
    public var shareRef: PanShareRef?
    public var isTransferFree: Bool
    public var downloadedBytes: Int64
    public var totalBytes: Int64
    public var savedAt: Date = Date()

    public init(
        panKind: PanKind,
        accountFingerprint: String,
        fileName: String,
        destinationPath: String,
        fileEntry: PanFileEntry,
        shareRef: PanShareRef?,
        isTransferFree: Bool,
        downloadedBytes: Int64,
        totalBytes: Int64
    ) {
        self.panKind = panKind
        self.accountFingerprint = accountFingerprint
        self.fileName = fileName
        self.destinationPath = destinationPath
        self.fileEntry = fileEntry
        self.shareRef = shareRef
        self.isTransferFree = isTransferFree
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
    }
}

public enum PendingStore {
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("pending.json") }

    public static func load() -> [PendingTaskRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([PendingTaskRecord].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ list: [PendingTaskRecord]) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Completed download history item.
public struct CompletedRecord: Codable, Identifiable, Equatable {
    public var id: UUID = UUID()
    public var panKind: PanKind
    public var fileName: String
    public var destinationPath: String
    public var totalBytes: Int64
    public var peakBps: Int64
    public var completedAt: Date = Date()
}

public enum CompletedStore {
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("completed.json") }

    public static func load() -> [CompletedRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([CompletedRecord].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ list: [CompletedRecord]) {
        if let data = try? JSONEncoder().encode(Array(list.prefix(300))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Risk Advisor samples store.
public enum AdvisorStore {
    private static var fileURL: URL { AppStorageDir.root.appendingPathComponent("advisor.json") }

    public static func load() -> [AdvisorSample] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([AdvisorSample].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ list: [AdvisorSample]) {
        if let data = try? JSONEncoder().encode(Array(list.suffix(200))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Deduplicated redacted log entry.
public struct LogEntry: Identifiable, Equatable {
    public let id = UUID()
    public let timestamp: Date
    public let message: String
    public var repeatCount: Int = 1
}

/// Live observable download task row model.
public enum TaskRunState: String, Equatable {
    case queued = "排队中"
    case preparing = "准备中"
    case downloading = "下载中"
    case paused = "已暂停"
    case completed = "已完成"
    case failed = "失败"
    case cancelled = "已取消"
}

@MainActor
public final class DownloadTaskItem: ObservableObject, Identifiable {
    public let id: UUID
    public let panKind: PanKind
    public let accountFingerprint: String
    public let fileEntry: PanFileEntry
    public let shareRef: PanShareRef?
    public let isTransferFree: Bool
    public let destinationPath: String

    @Published public var fileName: String
    @Published public var state: TaskRunState = .queued
    @Published public var downloadedBytes: Int64 = 0
    @Published public var totalBytes: Int64
    @Published public var speedBps: Double = 0
    @Published public var peakSpeedBps: Int64 = 0
    @Published public var activeConnections: Int = 0
    @Published public var targetConnections: Int = 0
    @Published public var laneProgress: [Double] = []
    @Published public var statusDetail: String = ""

    public var storedId: String? = nil
    public var activeDownloader: FusionDownloader? = nil

    public init(
        id: UUID = UUID(),
        panKind: PanKind,
        accountFingerprint: String,
        fileEntry: PanFileEntry,
        shareRef: PanShareRef?,
        isTransferFree: Bool,
        destinationPath: String,
        targetConnections: Int
    ) {
        self.id = id
        self.panKind = panKind
        self.accountFingerprint = accountFingerprint
        self.fileEntry = fileEntry
        self.shareRef = shareRef
        self.isTransferFree = isTransferFree
        self.destinationPath = destinationPath
        self.fileName = fileEntry.name
        self.totalBytes = fileEntry.size
        self.targetConnections = targetConnections
    }

    public var progressFraction: Double {
        guard totalBytes > 0 else { return state == .completed ? 1.0 : 0.0 }
        if state == .completed { return 1.0 }
        return min(0.999, max(0.0, Double(downloadedBytes) / Double(totalBytes)))
    }

    public var isPlayableMedia: Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["mp4", "mkv", "mov", "m4v", "avi", "flv", "webm", "ts", "mp3", "flac", "m4a"].contains(ext)
    }

    public func toPendingRecord() -> PendingTaskRecord {
        PendingTaskRecord(
            panKind: panKind,
            accountFingerprint: accountFingerprint,
            fileName: fileName,
            destinationPath: destinationPath,
            fileEntry: fileEntry,
            shareRef: shareRef,
            isTransferFree: isTransferFree,
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes
        )
    }
}
