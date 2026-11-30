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

/// Location of the MP4 `moov` atom (index table) for watch-while-downloading support.
public struct Mp4MoovInfo: Equatable, Sendable {
    public let offset: Int64
    public let size: Int64
    public let isAtTail: Bool

    public init(offset: Int64, size: Int64, isAtTail: Bool) {
        self.offset = offset
        self.size = size
        self.isAtTail = isAtTail
    }
}

/// Pure ISO-BMFF MP4 box parser to detect tail `moov` atoms so non-faststart MP4s
/// can have their index table prefetched for immediate playback in VLC / IINA.
public enum Mp4Moov {
    public static let headProbeBytes = 64 * 1024
    public static let tailProbeBytes = 128 * 1024

    public static func looksLikeMp4(_ fileNameOrUrl: String) -> Bool {
        guard !fileNameOrUrl.isEmpty else { return false }
        var s = fileNameOrUrl
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        guard let dot = s.lastIndex(of: ".") else { return false }
        let ext = String(s[s.index(after: dot)...]).lowercased()
        return ext == "mp4" || ext == "m4v" || ext == "mov"
    }

    /// Parses leading ISO-BMFF boxes to find where `mdat` ends.
    /// Returns `nil` if `moov` is already at the head (faststart) or structure is unrecognized.
    public static func findMdatEnd(head: Data, totalSize: Int64) -> Int64? {
        let len = head.count
        guard len >= 8, totalSize > 0 else { return nil }

        return head.withUnsafeBytes { raw -> Int64? in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var pos: Int64 = 0
            for _ in 0..<16 {
                if pos + 8 > Int64(len) { return nil }
                var size = readU32(ptr, Int(pos))
                let type = readType(ptr, Int(pos) + 4)
                var headerLen: Int64 = 8

                if size == 1 {
                    if pos + 16 > Int64(len) { return nil }
                    size = readU64(ptr, Int(pos) + 8)
                    headerLen = 16
                } else if size == 0 {
                    return nil
                }

                if size < headerLen { return nil }
                let boxEnd = pos + size
                if boxEnd > totalSize { return nil }

                if type == "moov" { return nil } // Already faststart!
                if type == "mdat" {
                    return boxEnd < totalSize ? boxEnd : nil
                }

                pos = boxEnd
                if pos >= totalSize { return nil }
            }
            return nil
        }
    }

    /// Searches tail bytes (starting at `tailStartOffset`) for the `moov` box.
    public static func findMoovInTail(tail: Data, tailStartOffset: Int64, totalSize: Int64) -> Mp4MoovInfo? {
        let len = tail.count
        guard len >= 8 else { return nil }

        return tail.withUnsafeBytes { raw -> Mp4MoovInfo? in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var pos: Int64 = 0
            for _ in 0..<64 {
                if pos + 8 > Int64(len) { break }
                var size = readU32(ptr, Int(pos))
                let type = readType(ptr, Int(pos) + 4)
                var headerLen: Int64 = 8

                if size == 1 {
                    if pos + 16 > Int64(len) { break }
                    size = readU64(ptr, Int(pos) + 8)
                    headerLen = 16
                } else if size == 0 {
                    break
                }

                if size < headerLen { break }
                let boxEnd = pos + size
                if type == "moov" {
                    let absOffset = tailStartOffset + pos
                    if absOffset >= 0 && absOffset + size <= totalSize {
                        return Mp4MoovInfo(offset: absOffset, size: size, isAtTail: true)
                    }
                    return nil
                }
                if boxEnd > Int64(len) { break }
                pos = boxEnd
            }

            // Byte-scan fallback
            for i in 0...(len - 8) {
                if ptr[i + 4] == 0x6D && ptr[i + 5] == 0x6F && ptr[i + 6] == 0x6F && ptr[i + 7] == 0x76 {
                    let size = readU32(ptr, i)
                    if size < 8 { continue }
                    let absOffset = tailStartOffset + Int64(i)
                    if absOffset >= 0 && absOffset + size <= totalSize {
                        return Mp4MoovInfo(offset: absOffset, size: size, isAtTail: true)
                    }
                }
            }
            return nil
        }
    }

    private static func readU32(_ ptr: UnsafePointer<UInt8>, _ i: Int) -> Int64 {
        (Int64(ptr[i]) << 24) | (Int64(ptr[i + 1]) << 16) | (Int64(ptr[i + 2]) << 8) | Int64(ptr[i + 3])
    }

    private static func readU64(_ ptr: UnsafePointer<UInt8>, _ i: Int) -> Int64 {
        let hi = readU32(ptr, i)
        let lo = readU32(ptr, i + 4)
        if hi > 0x7FFF_FFFF { return Int64.max }
        return (hi << 32) | lo
    }

    private static func readType(_ ptr: UnsafePointer<UInt8>, _ i: Int) -> String {
        String(bytes: [ptr[i], ptr[i + 1], ptr[i + 2], ptr[i + 3]], encoding: .isoLatin1) ?? ""
    }
}
