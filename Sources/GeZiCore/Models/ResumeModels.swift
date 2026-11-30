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

/// A single byte-range chunk persisted inside a `.geziresume` file.
/// Represents inclusive byte range `[start, end]` with `position` bytes already written from `start`.
public struct ResumeChunk: Codable, Equatable, Sendable {
    public var start: Int64
    public var end: Int64
    /// Number of bytes already downloaded within `[start, end]`.
    public var position: Int64

    public init(start: Int64, end: Int64, position: Int64 = 0) {
        self.start = start
        self.end = end
        self.position = position
    }

    public var length: Int64 {
        end >= start ? (end - start + 1) : 0
    }

    public var remaining: Int64 {
        max(0, length - position)
    }

    public var isDone: Bool {
        position >= length
    }

    public var nextByteOffset: Int64 {
        start + position
    }
}

/// Complete persisted resume state stored alongside the destination file (`<dest>.geziresume`).
public struct ResumeState: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var totalBytes: Int64
    public var validator: String
    public var sourceKey: String
    public var savedAtUtc: Date
    public var chunks: [ResumeChunk]

    public init(
        version: Int = ResumeState.currentVersion,
        totalBytes: Int64 = 0,
        validator: String = "",
        sourceKey: String = "",
        savedAtUtc: Date = Date(),
        chunks: [ResumeChunk] = []
    ) {
        self.version = version
        self.totalBytes = totalBytes
        self.validator = validator
        self.sourceKey = sourceKey
        self.savedAtUtc = savedAtUtc
        self.chunks = chunks
    }

    public var downloadedBytes: Int64 {
        chunks.reduce(0) { $0 + min($1.length, max(0, $1.position)) }
    }

    public var isComplete: Bool {
        isUsable() && chunks.allSatisfy(\.isDone) && downloadedBytes == totalBytes
    }

    /// Validates full contiguous coverage `[0, totalBytes - 1]` with valid chunk bounds.
    public func isUsable() -> Bool {
        guard totalBytes > 0, !chunks.isEmpty else { return false }
        let sorted = chunks.sorted { $0.start < $1.start }
        var expected: Int64 = 0
        for c in sorted {
            if c.start != expected { return false }
            if c.end < c.start { return false }
            if c.position < 0 || c.position > c.length { return false }
            expected = c.end + 1
        }
        return expected == totalBytes
    }
}

/// Decision for whether an existing `.geziresume` state can safely be reused.
public enum ResumeDecision: Equatable, Sendable {
    case resume(ResumeState)
    case restart(reason: String)
}

/// Evaluates whether an on-disk `.geziresume` matches the incoming download job.
public enum ResumePolicy {
    public static func evaluate(
        existing: ResumeState?,
        expectedTotalBytes: Int64,
        expectedValidator: String?,
        expectedSourceKey: String?
    ) -> ResumeDecision {
        guard let state = existing else {
            return .restart(reason: "无续传记录")
        }
        guard state.isUsable() else {
            return .restart(reason: "续传记录损坏或分片不连续")
        }
        if expectedTotalBytes > 0 && state.totalBytes != expectedTotalBytes {
            return .restart(reason: "文件总长已变化（本地 \(state.totalBytes) != 远端 \(expectedTotalBytes)）")
        }
        if let expKey = expectedSourceKey, !expKey.isEmpty, !state.sourceKey.isEmpty, expKey != state.sourceKey {
            return .restart(reason: "源文件指纹不一致")
        }
        if let expVal = expectedValidator, !expVal.isEmpty, !state.validator.isEmpty, expVal != state.validator {
            return .restart(reason: "远端校验标识（ETag/Last-Modified）已变化")
        }
        return .resume(state)
    }
}
