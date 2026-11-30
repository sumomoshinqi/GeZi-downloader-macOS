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

/// Supported cloud drive providers (matches upstream integer raw values for state compatibility).
public enum PanKind: Int, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case quark = 0
    case uc = 1
    case aliyun = 2
    case xunlei = 3

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .quark: return "夸克网盘"
        case .uc: return "UC网盘"
        case .aliyun: return "阿里云盘"
        case .xunlei: return "迅雷云盘"
        }
    }

    public var shortName: String {
        switch self {
        case .quark: return "夸克"
        case .uc: return "UC"
        case .aliyun: return "阿里"
        case .xunlei: return "迅雷"
        }
    }

    public var keyName: String {
        switch self {
        case .quark: return "quark"
        case .uc: return "uc"
        case .aliyun: return "aliyun"
        case .xunlei: return "xunlei"
        }
    }

    public var defaultConcurrency: Int {
        switch self {
        case .quark: return 512
        case .uc: return 256
        case .aliyun: return 64
        case .xunlei: return 16
        }
    }

    public var recommendedSafeCap: Int {
        defaultConcurrency
    }

    public var supportsTransferFree: Bool {
        switch self {
        case .quark, .uc: return true
        case .aliyun, .xunlei: return false
        }
    }

    public static func from(raw: Int) -> PanKind {
        PanKind(rawValue: raw) ?? .quark
    }
}

/// Parsed share reference from a URL or share text snippet.
public struct PanShareRef: Codable, Equatable, Hashable, Sendable {
    public var kind: PanKind
    public var shareId: String
    public var passcode: String
    public var startFid: String
    public var rawUrl: String

    public var hasPasscode: Bool { !passcode.isEmpty }

    public init(
        kind: PanKind,
        shareId: String,
        passcode: String = "",
        startFid: String = "0",
        rawUrl: String = ""
    ) {
        self.kind = kind
        self.shareId = shareId
        self.passcode = passcode
        self.startFid = startFid
        self.rawUrl = rawUrl
    }

    public var canonicalUrl: String {
        let base: String
        switch kind {
        case .quark:
            base = "https://pan.quark.cn/s/\(shareId)"
        case .uc:
            base = "https://drive.uc.cn/s/\(shareId)"
        case .aliyun:
            base = "https://www.alipan.com/s/\(shareId)"
        case .xunlei:
            base = "https://pan.xunlei.com/s/\(shareId)"
        }
        return passcode.isEmpty ? base : "\(base)?pwd=\(passcode)"
    }
}

/// Unified file/folder entry returned by all four cloud providers.
public struct PanFileEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { "\(fid)|\(name)" }
    public var fid: String
    public var name: String
    public var size: Int64
    public var isDir: Bool
    public var token: String
    public var md5: String?
    public var sha1: String?
    public var sha256: String?
    public var relativePath: String

    public init(
        fid: String,
        name: String,
        size: Int64 = 0,
        isDir: Bool = false,
        token: String = "",
        md5: String? = nil,
        sha1: String? = nil,
        sha256: String? = nil,
        relativePath: String = ""
    ) {
        self.fid = fid
        self.name = name
        self.size = size
        self.isDir = isDir
        self.token = token
        self.md5 = md5
        self.sha1 = sha1
        self.sha256 = sha256
        self.relativePath = relativePath
    }
}

/// Capabilities declared by a cloud drive provider.
public struct PanCapabilities: Equatable, Sendable {
    public var transferFree: Bool
    public var needsCaptcha: Bool
    public var needsSignature: Bool
    public var supportsPasscode: Bool
    public var supportsSubFolder: Bool
    public var requiresLogin: Bool
    public var note: String

    public init(
        transferFree: Bool = false,
        needsCaptcha: Bool = false,
        needsSignature: Bool = false,
        supportsPasscode: Bool = true,
        supportsSubFolder: Bool = true,
        requiresLogin: Bool = true,
        note: String = ""
    ) {
        self.transferFree = transferFree
        self.needsCaptcha = needsCaptcha
        self.needsSignature = needsSignature
        self.supportsPasscode = supportsPasscode
        self.supportsSubFolder = supportsSubFolder
        self.requiresLogin = requiresLogin
        self.note = note
    }
}

/// Storage quota info for a logged-in cloud account.
public struct PanSpaceInfo: Codable, Equatable, Sendable {
    public var total: Int64
    public var used: Int64

    public init(total: Int64 = 0, used: Int64 = 0) {
        self.total = total
        self.used = used
    }

    public var usedRatio: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(used) / Double(total)))
    }
}

/// Tri-state result of probing whether a share link is still alive.
public enum ShareProbeStatus: Int, Codable, Sendable {
    case unknown = 0
    case alive = 1
    case invalid = 2
}

public struct ShareProbeResult: Codable, Equatable, Sendable {
    public var status: ShareProbeStatus
    public var reason: String

    public init(status: ShareProbeStatus = .unknown, reason: String = "") {
        self.status = status
        self.reason = reason
    }

    public var isAlive: Bool { status == .alive }
    public var isInvalid: Bool { status == .invalid }
}

/// Resolved direct download link ready for the download engine.
public struct DownloadLink: Codable, Equatable, Sendable {
    public var fid: String
    public var downloadUrl: String
    public var name: String
    public var size: Int64
    public var md5: String?
    public var sha1: String?
    public var sha256: String?
    /// Temporary transferred file/folder ID in own drive (must only be cleaned AFTER download terminates).
    public var storedId: String?

    public init(
        fid: String = "",
        downloadUrl: String = "",
        name: String = "",
        size: Int64 = 0,
        md5: String? = nil,
        sha1: String? = nil,
        sha256: String? = nil,
        storedId: String? = nil
    ) {
        self.fid = fid
        self.downloadUrl = downloadUrl
        self.name = name
        self.size = size
        self.md5 = md5
        self.sha1 = sha1
        self.sha256 = sha256
        self.storedId = storedId
    }
}

/// Structured error raised by cloud drive providers.
public struct PanApiError: LocalizedError, Sendable {
    public let message: String
    public let code: String?
    public let httpStatus: Int?

    public init(_ message: String, code: String? = nil, httpStatus: Int? = nil) {
        self.message = message
        self.code = code
        self.httpStatus = httpStatus
    }

    public var errorDescription: String? { message }
}
