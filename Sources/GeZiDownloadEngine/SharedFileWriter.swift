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

/// Unified shared-file concurrent writer using POSIX `pwrite` with bounded memory backpressure
/// and offset-sorted batch coalescing (HDD head-seek friendly, zero post-download merge phase).
public actor SharedFileWriter {
    private struct Packet {
        let offset: Int64
        let data: Data
    }

    public let path: String
    public let isHdd: Bool
    private let maxBufferBytes: Int64
    private let flushThresholdBytes: Int64
    private let flushThresholdPackets: Int

    private var fd: Int32 = -1
    private var pending: [Packet] = []
    private var bufferedBytes: Int64 = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var closed = false
    private var writeError: Error?

    public init(path: String, totalBytes: Int64, isResume: Bool, isHdd: Bool) throws {
        self.path = path
        self.isHdd = isHdd
        self.maxBufferBytes = DownloadSizing.memoryBufferBytes(isHdd: isHdd)
        self.flushThresholdBytes = isHdd ? DownloadSizing.hddBatchMaxBytes : (8 * 1024 * 1024)
        self.flushThresholdPackets = isHdd ? DownloadSizing.hddBatchMaxCount : 128

        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }

        let flags: Int32 = isResume ? (O_CREAT | O_RDWR) : (O_CREAT | O_RDWR | O_TRUNC)
        let opened = open(path, flags, 0o644)
        guard opened >= 0 else {
            throw PanApiError("无法打开目标文件写入：\(String(cString: strerror(errno)))")
        }
        self.fd = opened

        if totalBytes > 0 {
            var st = stat()
            let curSize: Int64 = (fstat(opened, &st) == 0) ? st.st_size : 0
            if !isResume || curSize < totalBytes {
                if ftruncate(opened, off_t(totalBytes)) != 0 {
                    close(opened)
                    self.fd = -1
                    throw PanApiError("磁盘空间不足或预分配文件失败：\(String(cString: strerror(errno)))")
                }
            }
        }
    }

    deinit {
        if fd >= 0 {
            Darwin.close(fd)
        }
    }

    /// Enqueues a write packet at exact file `offset`. Applies backpressure when buffer reaches cap.
    public func write(offset: Int64, data: Data) async throws {
        if let err = writeError { throw err }
        guard !closed, fd >= 0 else { throw PanApiError("文件写入器已关闭") }
        guard !data.isEmpty else { return }

        while bufferedBytes >= maxBufferBytes && !closed {
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }
        if let err = writeError { throw err }
        guard !closed, fd >= 0 else { throw PanApiError("文件写入器已关闭") }

        pending.append(Packet(offset: offset, data: data))
        bufferedBytes += Int64(data.count)

        if bufferedBytes >= flushThresholdBytes || pending.count >= flushThresholdPackets {
            try flushBatch()
        }
    }

    /// Flushes all buffered writes sorted by offset for sequential disk locality.
    public func flushAll(syncToDisk: Bool = false) throws {
        try flushBatch()
        if syncToDisk && fd >= 0 {
            _ = fsync(fd)
        }
    }

    public func closeWriter(syncToDisk: Bool = true) throws {
        defer {
            closed = true
            if fd >= 0 {
                Darwin.close(fd)
                fd = -1
            }
            let w = waiters
            waiters.removeAll()
            w.forEach { $0.resume() }
        }
        if fd >= 0 {
            try flushAll(syncToDisk: syncToDisk)
        }
    }

    private func flushBatch() throws {
        guard !pending.isEmpty, fd >= 0 else { return }
        let batch = pending.sorted { $0.offset < $1.offset }
        pending.removeAll(keepingCapacity: true)
        let batchBytes = bufferedBytes
        bufferedBytes = 0

        let resumeWaiters = waiters
        waiters.removeAll()
        resumeWaiters.forEach { $0.resume() }

        for pkt in batch {
            try pwriteAll(fd: fd, offset: pkt.offset, data: pkt.data)
        }
        _ = batchBytes
    }

    private func pwriteAll(fd: Int32, offset: Int64, data: Data) throws {
        var errOut: Error?
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < data.count {
                let n = Darwin.pwrite(fd, base.advanced(by: written), data.count - written, off_t(offset + Int64(written)))
                if n < 0 {
                    if errno == EINTR { continue }
                    errOut = PanApiError("写盘失败：\(String(cString: strerror(errno)))")
                    return
                }
                if n == 0 {
                    errOut = PanApiError("写盘失败：写入 0 字节")
                    return
                }
                written += n
            }
        }
        if let errOut {
            writeError = errOut
            throw errOut
        }
    }
}
