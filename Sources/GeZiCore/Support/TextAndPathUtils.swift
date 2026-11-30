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

/// Heuristic local scorer for candidate CDN direct download links.
public enum LinkQuality {
    public static func score(_ url: String?) -> Int {
        guard let url, url.count > 20 else { return -1 }
        let lower = url.lowercased()
        var s = 0
        if lower.hasPrefix("https://") { s += 100 }
        if lower.contains("auth_key=") { s += 30 }
        if lower.contains("expires=") { s += 15 }
        if lower.contains("signature=") { s += 15 }
        if lower.contains(".quark.cn") { s += 10 }
        if lower.contains(".uc.cn") { s += 6 }
        if lower.contains("cdn") { s += 5 }
        if lower.contains("error") || lower.contains("denied") || lower.contains("forbidden") { s -= 200 }
        if url.count < 60 { s -= 20 }
        return s
    }
}

/// Idempotent secret redactor for runtime logs and exported diagnostics packs.
public enum LogRedactor {
    public static let mask = "***"
    private static let minSecretLength = 8

    private static let querySecretRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(Signature|sign|st|auth_key|authkey|token|access_token|refresh_token|pan_token|__puus|__pus|ckey|expires_key|e)[=:]([^&\s"'<>]{4,})"#,
        options: [.caseInsensitive]
    )

    private static let headerSecretRegex = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])(Authorization|Cookie|Set-Cookie|Bearer)\s*[:=]\s*(?:Bearer\s+)?([^\s\r\n，。;]{8,})"#,
        options: [.caseInsensitive]
    )

    private static let jwtSecretRegex = try! NSRegularExpression(
        pattern: #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{4,}"#,
        options: []
    )

    public static func redact(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var s = text

        // 1. Query secrets (preserve first 4 chars if >= 8 chars, idempotent)
        s = replaceMatches(in: s, regex: querySecretRegex) { str, match in
            let name = (str as NSString).substring(with: match.range(at: 1))
            let val = (str as NSString).substring(with: match.range(at: 2))
            return "\(name)=\(maskValue(val))"
        }

        // 2. Header secrets
        s = replaceMatches(in: s, regex: headerSecretRegex) { str, match in
            let name = (str as NSString).substring(with: match.range(at: 1))
            return "\(name)=\(mask)"
        }

        // 3. Standalone JWTs
        s = replaceMatches(in: s, regex: jwtSecretRegex) { _, _ in mask }

        return s
    }

    private static func maskValue(_ v: String) -> String {
        guard !v.isEmpty else { return v }
        if v.contains(mask) { return v }
        if v.count < minSecretLength { return mask }
        return String(v.prefix(4)) + mask
    }

    private static func replaceMatches(
        in input: String,
        regex: NSRegularExpression,
        transform: (String, NSTextCheckingResult) -> String
    ) -> String {
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var out = ""
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            }
            out += transform(input, m)
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            out += ns.substring(from: cursor)
        }
        return out
    }
}

/// Safe filename/path sanitization and conflict deduplication for macOS (POSIX/APFS/HFS+).
public enum PathUtil {
    private static let illegalChars = CharacterSet(charactersIn: "/:\0\r\n\t")

    /// Sanitizes a single path segment (prevents path traversal and macOS-illegal `/` or `:`).
    public static func sanitizeFileName(_ name: String, fallback: String = "unnamed") -> String {
        var cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.unicodeScalars.map { illegalChars.contains($0) ? "_" : String($0) }.joined()
        while cleaned.hasPrefix(".") && (cleaned == "." || cleaned == "..") {
            cleaned = "_" + cleaned
        }
        if cleaned.isEmpty { cleaned = fallback }
        // APFS/HFS+ component limit is 255 UTF-8 bytes
        if cleaned.utf8.count > 240 {
            let ext = (cleaned as NSString).pathExtension
            let base = (cleaned as NSString).deletingPathExtension
            let budget = max(16, 235 - ext.utf8.count)
            var truncated = ""
            for ch in base {
                if truncated.utf8.count + String(ch).utf8.count > budget { break }
                truncated.append(ch)
            }
            cleaned = ext.isEmpty ? truncated : "\(truncated).\(ext)"
        }
        return cleaned
    }

    /// Safely joins a relative path (possibly with subdirectories) beneath `baseDir`, rejecting escapes.
    public static func safeDestinationPath(baseDir: String, relativePath: String) -> String {
        let parts = relativePath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map(String.init)
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .map { sanitizeFileName($0) }

        var url = URL(fileURLWithPath: baseDir, isDirectory: true)
        if parts.isEmpty {
            url.appendPathComponent("unnamed")
        } else {
            for p in parts {
                url.appendPathComponent(p)
            }
        }
        return url.path
    }

    /// Deduplicates an existing file path by appending `(1)`, `(2)`, ... before the extension.
    public static func deduplicatePath(_ path: String, reserved: Set<String> = []) -> String {
        let fm = FileManager.default
        func taken(_ p: String) -> Bool {
            fm.fileExists(atPath: p) || reserved.contains(p)
        }
        if !taken(path) { return path }

        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent().path
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent

        for idx in 1...9999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            let candidate = (dir as NSString).appendingPathComponent(candidateName)
            if !taken(candidate) { return candidate }
        }
        let uuidName = ext.isEmpty ? "\(stem)_\(UUID().uuidString.prefix(6))" : "\(stem)_\(UUID().uuidString.prefix(6)).\(ext)"
        return (dir as NSString).appendingPathComponent(uuidName)
    }

    /// Stable account fingerprint (does not change on short-lived token refresh).
    public static func stableFingerprint(panKind: PanKind, accountIdOrDevice: String) -> String {
        let raw = "\(panKind.keyName):\(accountIdOrDevice.trimmingCharacters(in: .whitespacesAndNewlines))"
        return raw.isEmpty ? panKind.keyName : raw
    }
}

/// Cookie string parsing and manipulation helpers.
public enum CookieText {
    public static func parse(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for segment in raw.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let val = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                result[key] = val
            }
        }
        return result
    }

    public static func value(named name: String, in raw: String) -> String? {
        let lower = name.lowercased()
        for segment in raw.split(separator: ";") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            if key.lowercased() == lower {
                return String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    public static func strip(named name: String, from raw: String) -> String {
        let lower = name.lowercased()
        let kept = raw.split(separator: ";").compactMap { seg -> String? in
            let trimmed = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let eq = trimmed.firstIndex(of: "=") {
                let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                if key.lowercased() == lower { return nil }
            }
            return trimmed
        }
        return kept.joined(separator: "; ")
    }

    public static func join(_ dict: [String: String]) -> String {
        dict.keys.sorted().map { "\($0)=\(dict[$0] ?? "")" }.joined(separator: "; ")
    }

    /// Cleanly normalizes pasted cookies (strips optional `Cookie:` header prefix and line breaks).
    public static func normalize(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("cookie:") {
            s = String(s.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        s = s.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "; ")
        return s
    }
}

/// Consistent 1024-base byte formatting, speed formatting, and truncated progress percentage
/// (matches upstream GeZi v2.4.4 rules: never rounds 99.96% to 100%).
public enum FormatUtil {
    public static func bytes(_ count: Int64) -> String {
        let b = max(0, count)
        if b < 1024 { return "\(b) B" }
        let kb = Double(b) / 1024.0
        if kb < 1024.0 { return String(format: "%.2f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024.0 { return String(format: "%.2f MB", mb) }
        let gb = mb / 1024.0
        if gb < 1024.0 { return String(format: "%.2f GB", gb) }
        let tb = gb / 1024.0
        return String(format: "%.2f TB", tb)
    }

    public static func size(_ count: Int64) -> String {
        bytes(count)
    }

    public static func speed(_ bps: Double) -> String {
        guard bps > 0 else { return "0 B/s" }
        if bps < 1024.0 { return String(format: "%.0f B/s", bps) }
        let kb = bps / 1024.0
        if kb < 1024.0 { return String(format: "%.1f KB/s", kb) }
        let mb = kb / 1024.0
        if mb < 1024.0 { return String(format: "%.2f MB/s", mb) }
        return String(format: "%.2f GB/s", mb / 1024.0)
    }

    /// Truncated percentage (e.g., 99.99% stays 99.9% until downloaded == total).
    public static func percent(downloaded: Int64, total: Int64) -> String {
        guard total > 0 else { return "0.0%" }
        if downloaded >= total { return "100%" }
        let raw = (Double(max(0, downloaded)) / Double(total)) * 100.0
        let truncated = floor(raw * 10.0) / 10.0
        let capped = min(99.9, max(0.0, truncated))
        return String(format: "%.1f%%", capped)
    }

    public static func percent(_ downloaded: Int64, _ total: Int64) -> String {
        percent(downloaded: downloaded, total: total)
    }

    public static func eta(remainingBytes: Int64, bps: Double) -> String {
        guard remainingBytes > 0, bps > 1 else { return "--" }
        return eta(seconds: Double(remainingBytes) / bps)
    }

    public static func eta(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--" }
        let secs = Int(seconds)
        if secs < 60 { return "\(secs)秒" }
        let mins = secs / 60
        let remSecs = secs % 60
        if mins < 60 { return "\(mins)分\(remSecs)秒" }
        let hrs = mins / 60
        let remMins = mins % 60
        return "\(hrs)时\(remMins)分"
    }
}
