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

/// Atomic `.geziresume` persistence using the exact upstream `GZRESUME 1` line format.
/// Writes to a unique temporary file, calls `fsync`, and atomically `rename()`s into place
/// so abrupt termination or power loss never leaves a corrupt or missing resume file.
public enum FileResumeStore {
    public static let magic = "GZRESUME"
    public static let fileExtension = ".geziresume"

    public static func statePath(for destinationPath: String) -> String {
        destinationPath + fileExtension
    }

    public static func load(for destinationPath: String) -> ResumeState? {
        let path = statePath(for: destinationPath)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines)
        guard lines.count >= 3 else { return nil }

        let head = lines[0].trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard head.count >= 2, head[0] == magic,
              let ver = Int(head[1]), ver == ResumeState.currentVersion else {
            return nil
        }

        var state = ResumeState(version: ver)
        var chunks: [ResumeChunk] = []

        for line in lines.dropFirst() {
            if line.isEmpty { continue }
            guard let sp = line.firstIndex(of: " ") else { return nil }
            let tag = String(line[..<sp])
            let rest = String(line[line.index(after: sp)...]).trimmingCharacters(in: .whitespaces)

            switch tag {
            case "total":
                guard let total = Int64(rest) else { return nil }
                state.totalBytes = total
            case "validator":
                state.validator = decodeB64(rest)
            case "sourcekey":
                state.sourceKey = decodeB64(rest)
            case "saved":
                if let epochMs = Int64(rest) {
                    state.savedAtUtc = Date(timeIntervalSince1970: Double(epochMs) / 1000.0)
                }
            case "chunk":
                let parts = rest.split(separator: " ")
                guard parts.count >= 3,
                      let start = Int64(parts[0]),
                      let end = Int64(parts[1]),
                      let pos = Int64(parts[2]) else {
                    return nil
                }
                chunks.append(ResumeChunk(start: start, end: end, position: pos))
            default:
                break
            }
        }

        state.chunks = chunks
        return state.isUsable() ? state : nil
    }

    public static func save(_ state: ResumeState, for destinationPath: String) {
        guard !state.chunks.isEmpty else { return }
        var lines: [String] = []
        lines.reserveCapacity(state.chunks.count + 6)
        lines.append("\(magic) \(state.version)")
        lines.append("total \(state.totalBytes)")
        lines.append("validator \(encodeB64(state.validator))")
        lines.append("sourcekey \(encodeB64(state.sourceKey))")
        lines.append("saved \(Int64(state.savedAtUtc.timeIntervalSince1970 * 1000))")
        for c in state.chunks {
            lines.append("chunk \(c.start) \(c.end) \(c.position)")
        }
        let payload = Data((lines.joined(separator: "\n") + "\n").utf8)

        let path = statePath(for: destinationPath)
        let tmp = "\(path).\(UUID().uuidString.replacingOccurrences(of: "-", with: "")).tmp"

        let fd = open(tmp, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else { return }
        var wroteAll = false
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < payload.count {
                let n = Darwin.write(fd, base.advanced(by: written), payload.count - written)
                if n <= 0 { return }
                written += n
            }
            wroteAll = (fsync(fd) == 0)
        }
        close(fd)

        if wroteAll {
            if rename(tmp, path) != 0 {
                unlink(tmp)
            }
        } else {
            unlink(tmp)
        }
    }

    public static func clear(for destinationPath: String) {
        let path = statePath(for: destinationPath)
        try? FileManager.default.removeItem(atPath: path)
    }

    private static func encodeB64(_ s: String) -> String {
        guard !s.isEmpty else { return "" }
        return Data(s.utf8).base64EncodedString()
    }

    private static func decodeB64(_ s: String) -> String {
        guard !s.isEmpty, let d = Data(base64Encoded: s) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}
