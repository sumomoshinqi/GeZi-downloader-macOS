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

/// Configuration & specification for a single file download job.
public struct DownloadJobSpec: Sendable {
    public let id: UUID
    public let panKind: PanKind
    public let fileName: String
    public let destinationPath: String
    public let initialUrl: String
    public let expectedSize: Int64
    public let sourceKey: String
    public let headers: [String: String]
    public let maxConnections: Int
    public let hddMaxConnections: Int
    public let strictVerify: Bool
    public let useSystemProxy: Bool
    public let expectedMd5: String?
    public let expectedSha1: String?
    public let expectedSha256: String?

    public init(
        id: UUID = UUID(),
        panKind: PanKind,
        fileName: String,
        destinationPath: String,
        initialUrl: String,
        expectedSize: Int64 = 0,
        sourceKey: String = "",
        headers: [String: String] = [:],
        maxConnections: Int = 64,
        hddMaxConnections: Int = 128,
        strictVerify: Bool = false,
        useSystemProxy: Bool = false,
        expectedMd5: String? = nil,
        expectedSha1: String? = nil,
        expectedSha256: String? = nil
    ) {
        self.id = id
        self.panKind = panKind
        self.fileName = fileName
        self.destinationPath = destinationPath
        self.initialUrl = initialUrl
        self.expectedSize = expectedSize
        self.sourceKey = sourceKey
        self.headers = headers
        self.maxConnections = max(1, min(4096, maxConnections))
        self.hddMaxConnections = max(1, hddMaxConnections)
        self.strictVerify = strictVerify
        self.useSystemProxy = useSystemProxy
        self.expectedMd5 = expectedMd5
        self.expectedSha1 = expectedSha1
        self.expectedSha256 = expectedSha256
    }
}

/// Real-time progress snapshot emitted by `FusionDownloader`.
public struct DownloadProgressSnapshot: Sendable {
    public let downloadedBytes: Int64
    public let totalBytes: Int64
    public let speedBps: Double
    public let peakSpeedBps: Int64
    public let activeConnections: Int
    public let targetConnections: Int
    public let laneProgress: [Double] // Up to 32 visual lane ratios [0...1] for LaneStripView

    public init(
        downloadedBytes: Int64,
        totalBytes: Int64,
        speedBps: Double,
        peakSpeedBps: Int64,
        activeConnections: Int,
        targetConnections: Int,
        laneProgress: [Double] = []
    ) {
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.speedBps = speedBps
        self.peakSpeedBps = peakSpeedBps
        self.activeConnections = activeConnections
        self.targetConnections = targetConnections
        self.laneProgress = laneProgress
    }
}

public enum DownloadOutcome: Equatable, Sendable {
    case completed(totalBytes: Int64, peakBps: Int64, verifyDetail: String)
    case paused(downloadedBytes: Int64, totalBytes: Int64)
    case cancelled
    case failed(reason: String, stalled: Bool)
}

/// High-concurrency multi-connection Range download engine for macOS.
///
/// Faithfully implements all GeZi v2.4.4 engineering invariants:
/// - Unified shared-file POSIX `pwrite` with SSD/HDD coalescing & memory backpressure
/// - Dynamic work-stealing chunk splitting (eliminates slow tail)
/// - Never drops half-downloaded chunks on disconnect/error
/// - Early EOF strictly treated as retriable interruption (never hangs at 99%)
/// - Peer-median `SlowWatchdog` with dead-connection eviction
/// - Automatic exponential retry + dynamic direct-link refresh on 401/403/410
/// - 5-second sliding window speed smoothing
/// - Atomic `.geziresume` persistence on pause/failure, immediate cleanup on cancel
/// - MP4 tail `moov` prefetch (30s initial + 60s background retry) for watch-while-downloading
public final class FusionDownloader: @unchecked Sendable {
    public typealias LinkRefresher = @Sendable () async throws -> String
    public typealias ProgressHandler = @Sendable (DownloadProgressSnapshot) -> Void
    public typealias LogHandler = @Sendable (String) -> Void

    private let spec: DownloadJobSpec
    private let refreshLink: LinkRefresher?
    private let onProgress: ProgressHandler?
    private let onLog: LogHandler?

    private let controlLock = NSLock()
    private var _isPaused = false
    private var _isCancelled = false
    private var runningTask: Task<DownloadOutcome, Never>?

    public init(
        spec: DownloadJobSpec,
        refreshLink: LinkRefresher? = nil,
        onProgress: ProgressHandler? = nil,
        onLog: LogHandler? = nil
    ) {
        self.spec = spec
        self.refreshLink = refreshLink
        self.onProgress = onProgress
        self.onLog = onLog
    }

    public func pause() {
        controlLock.lock()
        _isPaused = true
        let t = runningTask
        controlLock.unlock()
        t?.cancel()
    }

    public func cancel() {
        controlLock.lock()
        _isCancelled = true
        let t = runningTask
        controlLock.unlock()
        t?.cancel()
    }

    private var isPaused: Bool { controlLock.withLock { _isPaused } }
    private var isCancelled: Bool { controlLock.withLock { _isCancelled } }

    /// Runs the download to a terminal state (completed / paused / cancelled / failed).
    /// Includes task-level retry (up to 3 attempts with 3s / 8s backoff) per v2.4.4.
    public func run() async -> DownloadOutcome {
        let task = Task<DownloadOutcome, Never> { [self] in
            let backoffs: [UInt64] = [3_000_000_000, 8_000_000_000]
            var lastError = "未知错误"
            var observedStall = false

            for attempt in 1...3 {
                if isCancelled {
                    cleanupCancelledFiles()
                    return .cancelled
                }
                if isPaused {
                    return currentPausedOutcome()
                }

                let outcome = await runSingleAttempt()
                switch outcome {
                case .completed, .paused, .cancelled:
                    return outcome
                case .failed(let reason, let stalled):
                    lastError = reason
                    if stalled { observedStall = true }
                    if isCancelled {
                        cleanupCancelledFiles()
                        return .cancelled
                    }
                    if isPaused {
                        return currentPausedOutcome()
                    }
                    onLog?("[\(spec.fileName)] 第 \(attempt)/3 次失败：\(reason)")
                    if attempt < 3 {
                        let wait = backoffs[min(attempt - 1, backoffs.count - 1)]
                        try? await Task.sleep(nanoseconds: wait)
                    }
                }
            }
            return .failed(reason: lastError, stalled: observedStall)
        }

        controlLock.withLock { runningTask = task }
        let res = await task.value
        controlLock.withLock { runningTask = nil }
        return res
    }

    // MARK: - Single Attempt Coordinator

    private final class ChunkState {
        let id: Int
        var start: Int64
        var end: Int64
        var position: Int64
        var inFlight: Bool = false
        var workerId: Int? = nil

        init(id: Int, start: Int64, end: Int64, position: Int64 = 0) {
            self.id = id
            self.start = start
            self.end = end
            self.position = position
        }

        var length: Int64 { end >= start ? (end - start + 1) : 0 }
        var remaining: Int64 { max(0, length - position) }
        var isDone: Bool { position >= length }
        var nextOffset: Int64 { start + position }

        func toResumeChunk() -> ResumeChunk {
            ResumeChunk(start: start, end: end, position: min(length, position))
        }
    }

    private actor Coordinator {
        var chunks: [ChunkState] = []
        var nextChunkId: Int = 0
        var activeWorkers: [Int: (chunkId: Int, task: Task<Void, Never>, lastBytes: Int64, lastSampleTime: Date, currentBps: Double)] = [:]
        var currentUrl: String
        var totalBytes: Int64
        var validator: String
        var sourceKey: String
        var speedSamples: [(time: Date, bytes: Int64)] = []
        var totalDownloaded: Int64 = 0
        var peakBps: Int64 = 0
        var rateLimitUntil: Date = .distantPast
        var linkRefreshing = false
        var fatalError: String? = nil
        var stallCount: Int = 0
        var lastResumeSave = Date.distantPast

        init(url: String, totalBytes: Int64, validator: String, sourceKey: String, initialChunks: [ResumeChunk]) {
            self.currentUrl = url
            self.totalBytes = totalBytes
            self.validator = validator
            self.sourceKey = sourceKey
            for c in initialChunks {
                let st = ChunkState(id: nextChunkId, start: c.start, end: c.end, position: c.position)
                nextChunkId += 1
                chunks.append(st)
                totalDownloaded += min(st.length, max(0, st.position))
            }
            speedSamples.append((Date(), totalDownloaded))
        }

        func claimNextChunk(workerId: Int, minSplitBytes: Int64 = 256 * 1024) -> (id: Int, start: Int64, end: Int64, nextOffset: Int64)? {
            // 1) Grab first unfinished chunk not currently in flight
            if let c = chunks.first(where: { !$0.isDone && !$0.inFlight }) {
                c.inFlight = true
                c.workerId = workerId
                return (c.id, c.start, c.end, c.nextOffset)
            }

            // 2) Work-stealing: split largest active chunk in half if remaining >= 2 * minSplitBytes
            var candidate: ChunkState? = nil
            var bestRem: Int64 = 0
            for c in chunks where !c.isDone && c.remaining >= minSplitBytes * 2 {
                if c.remaining > bestRem {
                    bestRem = c.remaining
                    candidate = c
                }
            }
            guard let target = candidate else { return nil }

            let half = target.remaining / 2
            let splitPoint = target.nextOffset + half
            guard splitPoint > target.nextOffset && splitPoint <= target.end else { return nil }

            let newChunk = ChunkState(id: nextChunkId, start: splitPoint, end: target.end, position: 0)
            nextChunkId += 1
            target.end = splitPoint - 1
            newChunk.inFlight = true
            newChunk.workerId = workerId
            chunks.append(newChunk)
            return (newChunk.id, newChunk.start, newChunk.end, newChunk.nextOffset)
        }

        func registerWorkerTask(workerId: Int, chunkId: Int, task: Task<Void, Never>) {
            activeWorkers[workerId] = (chunkId, task, 0, Date(), 0)
        }

        func unregisterWorker(workerId: Int) {
            activeWorkers.removeValue(forKey: workerId)
        }

        /// Records written bytes for a chunk and checks if the chunk's `end` was trimmed by work-stealing.
        /// Returns how many bytes of `dataLen` belong inside the chunk's current `[start, end]`.
        func recordProgress(chunkId: Int, workerId: Int, proposedCount: Int64) -> (accepted: Int64, chunkEnd: Int64, finished: Bool) {
            guard let c = chunks.first(where: { $0.id == chunkId }) else {
                return (0, -1, true)
            }
            let remaining = c.remaining
            let accepted = min(remaining, max(0, proposedCount))
            c.position += accepted
            totalDownloaded += accepted
            if var w = activeWorkers[workerId] {
                w.lastBytes += accepted
                activeWorkers[workerId] = w
            }
            return (accepted, c.end, c.isDone)
        }

        /// Releases a chunk cleanly (preserving exact `position` so half-chunks are NEVER dropped!).
        func releaseChunk(chunkId: Int, workerId: Int) {
            if let c = chunks.first(where: { $0.id == chunkId }) {
                if c.workerId == workerId {
                    c.inFlight = false
                    c.workerId = nil
                }
            }
            activeWorkers.removeValue(forKey: workerId)
        }

        func isAllDone() -> Bool {
            !chunks.isEmpty && chunks.allSatisfy(\.isDone)
        }

        func hasPendingOrInFlight() -> Bool {
            chunks.contains { !$0.isDone }
        }

        func setRateLimitBackoff(seconds: TimeInterval) {
            let until = Date().addingTimeInterval(seconds)
            if until > rateLimitUntil { rateLimitUntil = until }
        }

        func currentRateLimitWait() -> TimeInterval {
            max(0, rateLimitUntil.timeIntervalSinceNow)
        }

        func getUrl() -> String { currentUrl }
        func setUrl(_ u: String) { currentUrl = u }

        func tryBeginLinkRefresh() -> Bool {
            if linkRefreshing { return false }
            linkRefreshing = true
            return true
        }

        func endLinkRefresh(newUrl: String?) {
            if let u = newUrl, !u.isEmpty { currentUrl = u }
            linkRefreshing = false
        }

        func setFatalError(_ msg: String) {
            if fatalError == nil { fatalError = msg }
        }

        func getFatalError() -> String? { fatalError }

        /// 5-second sliding window speed + peer-median slow watchdog evaluation.
        func tickWatchdogAndSnapshot(targetConnections: Int) -> DownloadProgressSnapshot {
            let now = Date()
            speedSamples.append((now, totalDownloaded))
            let windowStart = now.addingTimeInterval(-5.0)
            while speedSamples.count > 2 && speedSamples[1].time < windowStart {
                speedSamples.removeFirst()
            }
            var speedBps: Double = 0
            if let oldest = speedSamples.first {
                let dt = now.timeIntervalSince(oldest.time)
                if dt >= 0.25 {
                    speedBps = Double(max(0, totalDownloaded - oldest.bytes)) / dt
                }
            }
            if Int64(speedBps) > peakBps {
                peakBps = Int64(speedBps)
            }

            // Compute per-worker speeds & run peer-median SlowWatchdog every 2s
            var speeds: [Double] = []
            var workerSnapshot: [(id: Int, chunkId: Int, bps: Double, dt: TimeInterval)] = []
            for (wid, info) in activeWorkers {
                let dt = now.timeIntervalSince(info.lastSampleTime)
                if dt >= 2.0 {
                    let bps = Double(info.lastBytes) / dt
                    speeds.append(bps)
                    workerSnapshot.append((wid, info.chunkId, bps, dt))
                    activeWorkers[wid] = (info.chunkId, info.task, 0, now, bps)
                }
            }

            if workerSnapshot.count >= SlowWatchdog.minMedianSamples {
                let med = SlowWatchdog.median(speeds)
                let dynFloor = SlowWatchdog.dynamicFloorFromMedian(medianBps: med, ratio: 0.5)
                let floorBps = SlowWatchdog.effectiveFloor(dynamicFloor: dynFloor, absoluteFloor: 8192)
                let remainingChunks = chunks.filter { !$0.isDone }.count
                let costMs = remainingChunks <= 8 ? SlowWatchdog.endgameReconnectCostMs : SlowWatchdog.reconnectCostMs

                for w in workerSnapshot where Int64(w.bps) < floorBps {
                    if let c = chunks.first(where: { $0.id == w.chunkId }),
                       SlowWatchdog.shouldReconnect(bps: w.bps, remainingBytes: c.remaining, costMs: costMs) {
                        stallCount += 1
                        activeWorkers[w.id]?.task.cancel()
                    }
                }
            }

            // Build up to 32 visual lane fill ratios sorted by file offset
            let sortedChunks = chunks.sorted { $0.start < $1.start }
            let lanes = buildLaneRatios(chunks: sortedChunks, buckets: 32)

            return DownloadProgressSnapshot(
                downloadedBytes: totalDownloaded,
                totalBytes: totalBytes,
                speedBps: speedBps,
                peakSpeedBps: peakBps,
                activeConnections: activeWorkers.count,
                targetConnections: targetConnections,
                laneProgress: lanes
            )
        }

        private func buildLaneRatios(chunks: [ChunkState], buckets: Int) -> [Double] {
            guard totalBytes > 0, buckets > 0 else { return [] }
            let bucketSize = Double(totalBytes) / Double(buckets)
            var filled = [Double](repeating: 0, count: buckets)
            for c in chunks where c.position > 0 {
                let doneStart = Double(c.start)
                let doneEnd = Double(c.start + c.position)
                let firstIdx = max(0, min(buckets - 1, Int(doneStart / bucketSize)))
                let lastIdx = max(0, min(buckets - 1, Int((doneEnd - 1) / bucketSize)))
                for idx in firstIdx...lastIdx {
                    let bStart = Double(idx) * bucketSize
                    let bEnd = bStart + bucketSize
                    let overlap = max(0, min(doneEnd, bEnd) - max(doneStart, bStart))
                    filled[idx] += overlap
                }
            }
            return filled.map { min(1.0, max(0.0, $0 / max(1.0, bucketSize))) }
        }

        func makeResumeState() -> ResumeState {
            let sorted = chunks.sorted { $0.start < $1.start }.map { $0.toResumeChunk() }
            return ResumeState(
                totalBytes: totalBytes,
                validator: validator,
                sourceKey: sourceKey,
                savedAtUtc: Date(),
                chunks: sorted
            )
        }

        func shouldSaveResumePeriodic() -> Bool {
            let now = Date()
            if now.timeIntervalSince(lastResumeSave) >= 3.0 {
                lastResumeSave = now
                return true
            }
            return false
        }
    }

    private func runSingleAttempt() async -> DownloadOutcome {
        // 1) Preflight probe (discover final URL, exact size, range support, validator)
        var activeUrl = spec.initialUrl
        let probe: PreflightInfo
        do {
            probe = try await HttpRangeTransport.preflightProbe(
                url: activeUrl,
                headers: spec.headers,
                useSystemProxy: spec.useSystemProxy
            )
            activeUrl = probe.finalUrl
        } catch let err as RangeTransportError where err.needsLinkRefresh {
            if let refresher = refreshLink, let fresh = try? await refresher(), !fresh.isEmpty {
                activeUrl = fresh
                do {
                    probe = try await HttpRangeTransport.preflightProbe(
                        url: activeUrl,
                        headers: spec.headers,
                        useSystemProxy: spec.useSystemProxy
                    )
                    activeUrl = probe.finalUrl
                } catch {
                    return .failed(reason: error.localizedDescription, stalled: false)
                }
            } else {
                return .failed(reason: err.localizedDescription, stalled: false)
            }
        } catch is CancellationError {
            return isCancelled ? .cancelled : currentPausedOutcome()
        } catch {
            return .failed(reason: error.localizedDescription, stalled: false)
        }

        let totalBytes = probe.totalBytes > 0 ? probe.totalBytes : spec.expectedSize
        let diskKind = DiskMedia.detect(forPath: spec.destinationPath)
        let isHdd = (diskKind == .hdd)

        // Fallback for unknown-size or non-Range streams
        if !probe.supportsRange || totalBytes <= 0 {
            return await runSequentialFallback(url: activeUrl, expectedSize: totalBytes, isHdd: isHdd)
        }

        // 2) Evaluate existing .geziresume
        let existingResume = FileResumeStore.load(for: spec.destinationPath)
        let fileExists = FileManager.default.fileExists(atPath: spec.destinationPath)
        let decision = ResumePolicy.evaluate(
            existing: fileExists ? existingResume : nil,
            expectedTotalBytes: totalBytes,
            expectedValidator: probe.validator,
            expectedSourceKey: spec.sourceKey
        )

        var targetConns = spec.maxConnections
        if isHdd {
            targetConns = min(targetConns, spec.hddMaxConnections)
        }
        // Reasonable chunk granularity: at least 256 KB per initial chunk
        let maxUsefulConns = max(1, Int(min(Int64(targetConns), (totalBytes + 256 * 1024 - 1) / (256 * 1024))))
        targetConns = max(1, min(targetConns, maxUsefulConns))

        let initialChunks: [ResumeChunk]
        let isResume: Bool
        switch decision {
        case .resume(let st):
            initialChunks = st.chunks
            isResume = true
            onLog?("[\(spec.fileName)] 命中续传记录：已下 \(FormatUtil.bytes(st.downloadedBytes)) / \(FormatUtil.bytes(totalBytes))")
        case .restart:
            initialChunks = Self.buildInitialChunks(totalBytes: totalBytes, workers: targetConns)
            isResume = false
        }

        // 3) Open shared file writer
        let writer: SharedFileWriter
        do {
            writer = try SharedFileWriter(path: spec.destinationPath, totalBytes: totalBytes, isResume: isResume, isHdd: isHdd)
        } catch {
            return .failed(reason: error.localizedDescription, stalled: false)
        }

        let coordinator = Coordinator(
            url: activeUrl,
            totalBytes: totalBytes,
            validator: probe.validator,
            sourceKey: spec.sourceKey,
            initialChunks: initialChunks
        )

        // Save initial resume state so abrupt crash immediately preserves layout
        FileResumeStore.save(await coordinator.makeResumeState(), for: spec.destinationPath)

        // 4) Optional background MP4 tail moov prefetch (30s budget + 60s retry) for watch-while-downloading
        let moovTask: Task<Void, Never>? = Mp4Moov.looksLikeMp4(spec.fileName) && totalBytes > Int64(Mp4Moov.headProbeBytes)
            ? Task { [self] in
                await self.prefetchMp4Moov(url: activeUrl, totalBytes: totalBytes, writer: writer)
            }
            : nil

        // 5) Progress + Watchdog ticker task (every 500ms)
        let tickerTask = Task { [self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { break }
                let snap = await coordinator.tickWatchdogAndSnapshot(targetConnections: targetConns)
                self.onProgress?(snap)
                if await coordinator.shouldSaveResumePeriodic() {
                    let st = await coordinator.makeResumeState()
                    FileResumeStore.save(st, for: self.spec.destinationPath)
                }
            }
        }

        // 6) Launch concurrent worker pool
        await withTaskGroup(of: Void.self) { group in
            for workerId in 0..<targetConns {
                group.addTask { [self] in
                    await self.workerLoop(workerId: workerId, coordinator: coordinator, writer: writer)
                }
            }
            await group.waitForAll()
        }

        tickerTask.cancel()
        moovTask?.cancel()

        // 7) Flush & finalize
        let finalState = await coordinator.makeResumeState()
        let finalSnap = await coordinator.tickWatchdogAndSnapshot(targetConnections: targetConns)
        onProgress?(finalSnap)

        if isCancelled {
            try? await writer.closeWriter(syncToDisk: false)
            cleanupCancelledFiles()
            return .cancelled
        }

        if isPaused {
            try? await writer.closeWriter(syncToDisk: true)
            FileResumeStore.save(finalState, for: spec.destinationPath)
            return .paused(downloadedBytes: finalState.downloadedBytes, totalBytes: totalBytes)
        }

        if let fatal = await coordinator.getFatalError() {
            try? await writer.closeWriter(syncToDisk: true)
            FileResumeStore.save(finalState, for: spec.destinationPath)
            let stalled = await coordinator.stallCount >= max(4, targetConns / 2)
            return .failed(reason: fatal, stalled: stalled)
        }

        do {
            try await writer.closeWriter(syncToDisk: true)
        } catch {
            FileResumeStore.save(finalState, for: spec.destinationPath)
            return .failed(reason: error.localizedDescription, stalled: false)
        }

        guard finalState.isComplete else {
            FileResumeStore.save(finalState, for: spec.destinationPath)
            return .failed(reason: "下载未完整结束（\(finalState.downloadedBytes)/\(totalBytes)）", stalled: true)
        }

        // 8) Integrity verification (Fast or Strict)
        let verifyOutcome = await IntegrityVerifier.verify(
            filePath: spec.destinationPath,
            expectedTotalBytes: totalBytes,
            chunks: finalState.chunks,
            panKind: spec.panKind,
            expectedMd5: spec.expectedMd5,
            expectedSha1: spec.expectedSha1,
            expectedSha256: spec.expectedSha256,
            strictMode: spec.strictVerify,
            sampleUrl: await coordinator.getUrl(),
            sampleHeaders: spec.headers,
            useSystemProxy: spec.useSystemProxy
        )

        if verifyOutcome.status == .failed {
            FileResumeStore.save(finalState, for: spec.destinationPath)
            return .failed(reason: verifyOutcome.detail, stalled: false)
        }

        // Clean up .geziresume on verified completion
        FileResumeStore.clear(for: spec.destinationPath)
        onLog?("[\(spec.fileName)] 下载完成（\(FormatUtil.bytes(totalBytes))，峰值 \(FormatUtil.speed(Double(finalSnap.peakSpeedBps)))，\(verifyOutcome.detail)）")
        return .completed(totalBytes: totalBytes, peakBps: finalSnap.peakSpeedBps, verifyDetail: verifyOutcome.detail)
    }

    private func workerLoop(workerId: Int, coordinator: Coordinator, writer: SharedFileWriter) async {
        var backoffMs: UInt64 = 150
        var consecutiveErrors = 0

        while !isPaused && !isCancelled && !Task.isCancelled {
            if await coordinator.getFatalError() != nil { return }

            let waitRl = await coordinator.currentRateLimitWait()
            if waitRl > 0 {
                try? await Task.sleep(nanoseconds: UInt64(waitRl * 1_000_000_000))
                if isPaused || isCancelled || Task.isCancelled { return }
            }

            guard let job = await coordinator.claimNextChunk(workerId: workerId) else {
                if await coordinator.isAllDone() { return }
                // Wait briefly for remaining tiny active chunks or re-queued retries
                try? await Task.sleep(nanoseconds: 120_000_000)
                if await !coordinator.hasPendingOrInFlight() { return }
                continue
            }

            let url = await coordinator.getUrl()
            let rangeStart = job.nextOffset
            let rangeEnd = job.end
            guard rangeStart <= rangeEnd else {
                await coordinator.releaseChunk(chunkId: job.id, workerId: workerId)
                continue
            }

            let streamTask = Task<Error?, Never> { [self] in
                final class CursorBox: @unchecked Sendable {
                    var value: Int64
                    init(_ v: Int64) { self.value = v }
                }
                let writeCursor = CursorBox(rangeStart)
                do {
                    try await HttpRangeTransport.streamRange(
                        url: url,
                        start: rangeStart,
                        end: rangeEnd,
                        headers: self.spec.headers,
                        useSystemProxy: self.spec.useSystemProxy,
                        timeout: 25
                    ) { data in
                        guard !data.isEmpty else { return }
                        let (accepted, _, finished) = await coordinator.recordProgress(
                            chunkId: job.id,
                            workerId: workerId,
                            proposedCount: Int64(data.count)
                        )
                        if accepted > 0 {
                            let toWrite = Int(accepted) == data.count ? data : data.prefix(Int(accepted))
                            try await writer.write(offset: writeCursor.value, data: toWrite)
                            writeCursor.value += accepted
                        }
                        if finished {
                            throw CancellationError()
                        }
                    }
                    return nil
                } catch is CancellationError {
                    return nil
                } catch {
                    return error
                }
            }

            // Register task handle so peer-median watchdog can cancel stalled worker
            let handleTask = Task { _ = await streamTask.value }
            await coordinator.registerWorkerTask(workerId: workerId, chunkId: job.id, task: handleTask)
            let err = await streamTask.value
            await coordinator.releaseChunk(chunkId: job.id, workerId: workerId)

            if isPaused || isCancelled || Task.isCancelled { return }

            if let err {
                consecutiveErrors += 1
                if let rt = err as? RangeTransportError {
                    if rt.needsLinkRefresh {
                        if let refresher = refreshLink {
                            if await coordinator.tryBeginLinkRefresh() {
                                do {
                                    let fresh = try await refresher()
                                    await coordinator.endLinkRefresh(newUrl: fresh)
                                    onLog?("[\(spec.fileName)] 直链失效，已自动刷新直链继续下载")
                                    consecutiveErrors = 0
                                    backoffMs = 150
                                    continue
                                } catch {
                                    await coordinator.endLinkRefresh(newUrl: nil)
                                    await coordinator.setFatalError("直链失效且自动刷新失败：\(error.localizedDescription)")
                                    return
                                }
                            } else {
                                try? await Task.sleep(nanoseconds: 500_000_000)
                                continue
                            }
                        } else {
                            await coordinator.setFatalError(rt.localizedDescription)
                            return
                        }
                    } else if case .rateLimited = rt {
                        await coordinator.setRateLimitBackoff(seconds: min(8.0, Double(backoffMs) / 1000.0 + 1.0))
                    } else if case .rangeIgnored = rt {
                        await coordinator.setFatalError(rt.localizedDescription)
                        return
                    }
                } else if err.localizedDescription.contains("写盘失败") {
                    // Only real disk errors abort immediately; transport errors always retry!
                    await coordinator.setFatalError(err.localizedDescription)
                    return
                }

                if consecutiveErrors > 30 {
                    await coordinator.setFatalError("连接连续失败过多：\(err.localizedDescription)")
                    return
                }

                try? await Task.sleep(nanoseconds: backoffMs * 1_000_000)
                backoffMs = min(5000, backoffMs * 2)
            } else {
                consecutiveErrors = 0
                backoffMs = 150
            }
        }
    }

    /// Prefetches tail MP4 `moov` box (30s initial budget, 60s background retry) for instant VLC/IINA playback.
    private func prefetchMp4Moov(url: String, totalBytes: Int64, writer: SharedFileWriter) async {
        for budgetSec in [30.0, 60.0] {
            if isCancelled || isPaused || Task.isCancelled { return }
            do {
                let headEnd = min(totalBytes - 1, Int64(Mp4Moov.headProbeBytes) - 1)
                let head = try await HttpRangeTransport.fetchRangeData(
                    url: url,
                    start: 0,
                    end: headEnd,
                    headers: spec.headers,
                    useSystemProxy: spec.useSystemProxy,
                    timeout: budgetSec
                )
                guard let mdatEnd = Mp4Moov.findMdatEnd(head: head, totalSize: totalBytes) else {
                    return // Already faststart or not tail-moov
                }
                let tailEnd = min(totalBytes - 1, mdatEnd + Int64(Mp4Moov.tailProbeBytes) - 1)
                let tail = try await HttpRangeTransport.fetchRangeData(
                    url: url,
                    start: mdatEnd,
                    end: tailEnd,
                    headers: spec.headers,
                    useSystemProxy: spec.useSystemProxy,
                    timeout: budgetSec
                )
                if let moov = Mp4Moov.findMoovInTail(tail: tail, tailStartOffset: mdatEnd, totalSize: totalBytes) {
                    let moovEnd = moov.offset + moov.size - 1
                    if moovEnd <= tailEnd {
                        let relStart = Int(moov.offset - mdatEnd)
                        let slice = tail.subdata(in: relStart..<(relStart + Int(moov.size)))
                        try await writer.write(offset: moov.offset, data: slice)
                    } else if moov.size <= 32 * 1024 * 1024 {
                        let fullMoov = try await HttpRangeTransport.fetchRangeData(
                            url: url,
                            start: moov.offset,
                            end: moovEnd,
                            headers: spec.headers,
                            useSystemProxy: spec.useSystemProxy,
                            timeout: budgetSec
                        )
                        try await writer.write(offset: moov.offset, data: fullMoov)
                    }
                    try? await writer.flushAll(syncToDisk: false)
                    onLog?("[\(spec.fileName)] 已预取 MP4 尾部 moov 索引（\(FormatUtil.bytes(moov.size))），支持边下边播")
                    return
                }
                return
            } catch {
                // Retry once with 60s budget
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func runSequentialFallback(url: String, expectedSize: Int64, isHdd: Bool) async -> DownloadOutcome {
        let writer: SharedFileWriter
        do {
            writer = try SharedFileWriter(path: spec.destinationPath, totalBytes: max(0, expectedSize), isResume: false, isHdd: isHdd)
        } catch {
            return .failed(reason: error.localizedDescription, stalled: false)
        }

        final class SequentialCursor: @unchecked Sendable {
            var value: Int64 = 0
        }
        let cursor = SequentialCursor()
        let startedAt = Date()
        do {
            let written = try await HttpRangeTransport.streamFull(
                url: url,
                headers: spec.headers,
                useSystemProxy: spec.useSystemProxy
            ) { data in
                let off = cursor.value
                cursor.value += Int64(data.count)
                try await writer.write(offset: off, data: data)
                let cur = cursor.value
                let dt = max(0.2, Date().timeIntervalSince(startedAt))
                let bps = Double(cur) / dt
                self.onProgress?(DownloadProgressSnapshot(
                    downloadedBytes: cur,
                    totalBytes: max(expectedSize, cur),
                    speedBps: bps,
                    peakSpeedBps: Int64(bps),
                    activeConnections: 1,
                    targetConnections: 1,
                    laneProgress: expectedSize > 0 ? [Double(cur) / Double(expectedSize)] : []
                ))
            }
            try await writer.closeWriter(syncToDisk: true)
            FileResumeStore.clear(for: spec.destinationPath)
            let dt = max(0.1, Date().timeIntervalSince(startedAt))
            return .completed(totalBytes: written, peakBps: Int64(Double(written) / dt), verifyDetail: "单流下载完成")
        } catch is CancellationError {
            try? await writer.closeWriter(syncToDisk: false)
            if isCancelled {
                cleanupCancelledFiles()
                return .cancelled
            }
            return .paused(downloadedBytes: cursor.value, totalBytes: expectedSize)
        } catch {
            try? await writer.closeWriter(syncToDisk: false)
            return .failed(reason: error.localizedDescription, stalled: false)
        }
    }

    private func cleanupCancelledFiles() {
        FileResumeStore.clear(for: spec.destinationPath)
        try? FileManager.default.removeItem(atPath: spec.destinationPath)
    }

    private func currentPausedOutcome() -> DownloadOutcome {
        if let st = FileResumeStore.load(for: spec.destinationPath) {
            return .paused(downloadedBytes: st.downloadedBytes, totalBytes: st.totalBytes)
        }
        return .paused(downloadedBytes: 0, totalBytes: spec.expectedSize)
    }

    /// Partitions `[0, totalBytes - 1]` into contiguous initial chunks.
    public static func buildInitialChunks(totalBytes: Int64, workers: Int) -> [ResumeChunk] {
        guard totalBytes > 0 else { return [] }
        let count = max(1, min(workers, Int(min(Int64(workers), totalBytes))))
        let base = totalBytes / Int64(count)
        let rem = totalBytes % Int64(count)
        var chunks: [ResumeChunk] = []
        chunks.reserveCapacity(count)
        var cursor: Int64 = 0
        for i in 0..<count {
            let len = base + (Int64(i) < rem ? 1 : 0)
            guard len > 0 else { continue }
            chunks.append(ResumeChunk(start: cursor, end: cursor + len - 1, position: 0))
            cursor += len
        }
        return chunks
    }
}
