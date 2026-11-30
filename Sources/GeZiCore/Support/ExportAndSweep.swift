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

/// Direct link exporter supporting Plain URLs, Labeled list, cURL, aria2c, and Motrix GUI snippets.
public enum LinkExporter {
    public enum Format: String, CaseIterable, Identifiable, Sendable {
        case aria2 = "aria2c 命令"
        case curl = "curl 命令"
        case motrixGui = "Motrix 图形界面"
        case labeled = "纯直链（带文件名）"
        case plainUrls = "纯直链（仅 URL）"

        public var id: String { rawValue }
    }

    public struct Item: Equatable, Sendable {
        public let url: String
        public let outputPath: String

        public init(url: String, outputPath: String) {
            self.url = url
            self.outputPath = outputPath
        }
    }

    private static let exportConcurrency = 16

    public static func build(
        items: [Item],
        userAgent: String,
        cookie: String,
        referer: String,
        format: Format
    ) -> String {
        var lines: [String] = []
        for item in items where !item.url.isEmpty {
            let outPath = item.outputPath.replacingOccurrences(of: "\\", with: "/")
            let mkdirPrefix = mkdirCommand(for: outPath)

            switch format {
            case .plainUrls:
                lines.append(item.url)

            case .labeled:
                let label = item.outputPath.isEmpty ? "(未知文件)" : item.outputPath
                lines.append("\(label)\t\(item.url)")

            case .aria2:
                var cmd = mkdirPrefix + "aria2c -c -x \(exportConcurrency) -s \(exportConcurrency) \"\(item.url)\""
                if !outPath.isEmpty { cmd += " -o \"\(outPath)\"" }
                if !userAgent.isEmpty { cmd += " -U \"\(userAgent)\"" }
                cmd += " --header=\"Cookie: \(cookie)\""
                if !referer.isEmpty { cmd += " --header=\"Referer: \(referer)\"" }
                lines.append(cmd)
                lines.append("")

            case .curl:
                var cmd = mkdirPrefix + "curl -L -C - \"\(item.url)\""
                if !outPath.isEmpty { cmd += " -o \"\(outPath)\"" }
                if !userAgent.isEmpty { cmd += " -A \"\(userAgent)\"" }
                if !cookie.isEmpty { cmd += " -b \"\(cookie)\"" }
                if !referer.isEmpty { cmd += " -e \"\(referer)\"" }
                lines.append(cmd)
                lines.append("")

            case .motrixGui:
                if !lines.isEmpty {
                    lines.append("──────────────────────────────")
                    lines.append("")
                }
                let fileName = (outPath as NSString).lastPathComponent
                lines.append("【文件名】→ 粘到「高级 → 文件名」（留空则自动识别）")
                lines.append(fileName)
                lines.append("")
                lines.append("【链接】→ 粘到「新建任务」最上面的输入框")
                lines.append(item.url)
                lines.append("")
                lines.append("【Referer】→ 粘到「高级 → Referer」")
                lines.append(referer)
                lines.append("")
                lines.append("【Cookie】→ 粘到「高级 → Cookie」   ★必填，不填会 412")
                lines.append(cookie)
                lines.append("")
                lines.append("【User-Agent】→ 粘到「高级 → User-Agent」（可留空）")
                lines.append(userAgent)
                lines.append("")
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mkdirCommand(for posixPath: String) -> String {
        guard let slash = posixPath.lastIndex(of: "/"), slash > posixPath.startIndex else {
            return ""
        }
        let dir = String(posixPath[..<slash])
        return "mkdir -p \"\(dir)\" && "
    }
}

/// Safe orphan part/resume sweeper (never touches legitimate multi-volume archives like `.part01.rar`).
public enum PartsSweeper {
    public static let defaultMaxAgeDays = 1

    public struct SweepResult: Equatable, Sendable {
        public var scanned: Int = 0
        public var removed: Int = 0
        public var skipped: Int = 0
        public var freedBytes: Int64 = 0
        public var rootsScanned: Int = 0

        public var anythingDone: Bool { removed > 0 }
    }

    /// Strictly recognizes ONLY GeZi's own part/meta artifacts (never generic `.part` substrings).
    public static func isGeZiPartFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty else { return false }
        let lower = name.lowercased()
        if lower.hasSuffix(".partmeta") || lower.hasSuffix(".qmeta") || lower.hasSuffix(".geziresume.tmp") {
            return true
        }
        if lower == "meta.json" { return true }
        return isPartSegmentName(name)
    }

    /// Matches exact engine segment naming `p000000` (p/P + 6 ASCII digits).
    public static func isPartSegmentName(_ name: String) -> Bool {
        let chars = Array(name)
        guard chars.count == 7, chars[0] == "p" || chars[0] == "P" else { return false }
        for i in 1..<7 {
            guard chars[i] >= "0" && chars[i] <= "9" else { return false }
        }
        return true
    }

    public static func sweep(
        directories: [String],
        maxAgeDays: Int = defaultMaxAgeDays,
        now: Date = Date()
    ) -> SweepResult {
        let ageDays = max(1, maxAgeDays)
        let cutoff = now.addingTimeInterval(-TimeInterval(ageDays) * 86400)
        let fm = FileManager.default
        var result = SweepResult()
        var visited = Set<String>()

        for rawDir in directories {
            let dir = rawDir.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dir.isEmpty, visited.insert(dir).inserted else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            result.rootsScanned += 1

            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for entry in entries {
                let full = (dir as NSString).appendingPathComponent(entry)
                guard isGeZiPartFile(full) else { continue }
                result.scanned += 1
                guard let attrs = try? fm.attributesOfItem(atPath: full),
                      let mtime = attrs[.modificationDate] as? Date else {
                    result.skipped += 1
                    continue
                }
                if mtime >= cutoff { continue }
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                do {
                    try fm.removeItem(atPath: full)
                    result.removed += 1
                    result.freedBytes += size
                } catch {
                    result.skipped += 1
                }
            }
        }
        return result
    }
}
