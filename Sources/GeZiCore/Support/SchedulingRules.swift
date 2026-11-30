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

/// Per-cloud-drive connection budgets (pure functions, zero mutable state).
public enum PanConnBudget {
    public static let quark = 4096
    public static let uc = 4096
    public static let aliyun = 4096
    public static let xunlei = 4096
    public static let panCount = 4
    public static let minBlockingFloor = 16

    public static func normalizePanKind(_ panKind: Int) -> Int {
        (panKind < 0 || panKind >= panCount) ? 0 : panKind
    }

    public static func budgetFor(_ kind: PanKind) -> Int {
        switch kind {
        case .quark: return quark
        case .uc: return uc
        case .aliyun: return aliyun
        case .xunlei: return xunlei
        }
    }

    public static func softCap(panBudget: Int, panRunning: Int) -> Int {
        guard panBudget > 0 else { return 1 }
        let running = max(1, panRunning)
        let share = max(1, panBudget / running)
        let soft = min(panBudget, share * 2)
        return max(1, soft)
    }

    public static func blockingMinimum(panBudget: Int, panRunning: Int) -> Int {
        guard panBudget > 0 else { return 1 }
        let running = max(1, panRunning)
        let share = max(1, panBudget / running)
        return min(share, minBlockingFloor)
    }
}

/// Three-level speed tier ceiling slider (Standard 512 / Boost 1024 / Overload 3000).
public enum SpeedTier: Int, Codable, CaseIterable, Identifiable, Sendable {
    case standard = 0
    case boost = 1
    case overload = 2

    public var id: Int { rawValue }

    public static let standardCeiling = 512
    public static let boostCeiling = 1024
    public static let overloadCeiling = 3000

    public static func normalize(_ raw: Int) -> SpeedTier {
        if raw <= 0 { return .standard }
        if raw >= 2 { return .overload }
        return .boost
    }

    public var ceiling: Int {
        switch self {
        case .standard: return Self.standardCeiling
        case .boost: return Self.boostCeiling
        case .overload: return Self.overloadCeiling
        }
    }

    public var name: String {
        switch self {
        case .standard: return "标准"
        case .boost: return "输出"
        case .overload: return "超载"
        }
    }

    public var hint: String {
        switch self {
        case .standard:
            return "标准：单文件最多 512 条连接。最稳，也最不容易触发网盘限流。"
        case .boost:
            return "输出：单文件最多 1024 条连接。连接多、并发高，适合大文件赶时间。"
        case .overload:
            return "超载：单文件最多 3000 条连接。极限压榨带宽，对路由器和网盘风控压力最大。"
        }
    }

    public func clamp(_ threads: Int) -> Int {
        guard threads > 0 else { return threads }
        return min(threads, ceiling)
    }

    public func visiblePresets(from allPresets: [Int]) -> [Int] {
        guard !allPresets.isEmpty else { return [] }
        let filtered = allPresets.filter { $0 <= ceiling }
        if !filtered.isEmpty { return filtered }
        return [allPresets.min() ?? 16]
    }
}

/// Pure calculation rules for chunk sizing, memory backpressure, and hash trust.
public enum DownloadSizing {
    public static let targetSeconds: Double = 5.0
    public static let maxSliceBytes: Int64 = 4 * 1024 * 1024
    public static let defaultInflightCap = 512
    public static let hddBatchMaxCount = 512
    public static let hddBatchMaxBytes: Int64 = 64 * 1024 * 1024

    /// Quark's API md5 metadata does not match actual file bytes; UC/Aliyun/Xunlei are trusted.
    public static func trustsExpectedHash(panKind: PanKind) -> Bool {
        panKind != .quark
    }

    /// Bounded write-coalescing memory buffer cap (512 MB HDD, 256 MB SSD).
    public static func memoryBufferBytes(isHdd: Bool) -> Int64 {
        isHdd ? 512 * 1024 * 1024 : 256 * 1024 * 1024
    }

    public static func plannedConcurrency(jobCount: Int, maxConcurrent: Int) -> Int {
        if jobCount == 1 { return 1 }
        return max(1, min(jobCount, maxConcurrent))
    }

    public static func panBucketBudget(totalBudget: Int, bucketCount: Int, totalCount: Int, minPerFile: Int) -> Int {
        let floor = max(1, minPerFile)
        guard totalBudget > 0, totalCount > 0, bucketCount > 0 else { return floor }
        let bc = min(bucketCount, totalCount)
        let b = Int((Int64(totalBudget) * Int64(bc)) / Int64(totalCount))
        return min(totalBudget, max(floor, b))
    }

    public static func adaptiveSliceBytes(avgPerConnBps: Double, minBytes: Int64) -> Int64 {
        guard avgPerConnBps > 0, minBytes > 0 else { return 0 }
        let want = avgPerConnBps * targetSeconds
        let clamped = min(Double(maxSliceBytes), max(Double(minBytes), want))
        return Int64(clamped)
    }

    public static func tailShrink(remaining: Int64, workers: Int, baseSlice: Int64, minBytes: Int64) -> Int64 {
        guard remaining > 0, baseSlice > 0, minBytes > 0 else { return 0 }
        let w = max(1, workers)
        let (limit, overflow) = Int64(w).multipliedReportingOverflow(by: baseSlice)
        if !overflow && remaining <= limit {
            let divided = remaining / Int64(w)
            return min(baseSlice, max(minBytes, divided))
        }
        return baseSlice
    }
}

/// Pure peer-median slow connection watchdog calculations.
public enum SlowWatchdog {
    public static let deathFloorBps: Int64 = 4 * 1024
    public static let minMedianSamples = 2
    public static let reconnectCostMs: Int64 = 1000
    public static let endgameReconnectCostMs: Int64 = 5000

    public static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.map { max(0.0, $0) }.sorted()
        let n = sorted.count
        if (n & 1) == 1 {
            return sorted[n / 2]
        }
        return (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
    }

    public static func dynamicFloorFromMedian(medianBps: Double, ratio: Double = 0.5) -> Int64 {
        guard medianBps > 0, ratio > 0 else { return 0 }
        return Int64(medianBps * ratio)
    }

    public static func effectiveFloor(dynamicFloor: Int64, absoluteFloor: Int64, deathFloor: Int64 = deathFloorBps) -> Int64 {
        let death = deathFloor > 0 ? deathFloor : deathFloorBps
        let chosen = dynamicFloor > 0 ? dynamicFloor : absoluteFloor
        return max(death, chosen)
    }

    public static func shouldReconnect(bps: Double, remainingBytes: Int64, costMs: Int64 = reconnectCostMs) -> Bool {
        guard remainingBytes > 0 else { return false }
        let cost = costMs > 0 ? costMs : reconnectCostMs
        if bps <= 0 { return true }
        let remainMs = Double(remainingBytes) * 1000.0 / bps
        return remainMs > Double(cost)
    }
}

/// Passive Risk Advisor sample observed from completed/stalled downloads.
public struct AdvisorSample: Codable, Equatable, Sendable {
    public var panKind: PanKind
    public var threads: Int
    public var peakBps: Int64
    public var stalled: Bool
    public var completed: Bool
    public var timestamp: Date

    public init(
        panKind: PanKind,
        threads: Int,
        peakBps: Int64,
        stalled: Bool,
        completed: Bool,
        timestamp: Date = Date()
    ) {
        self.panKind = panKind
        self.threads = threads
        self.peakBps = peakBps
        self.stalled = stalled
        self.completed = completed
        self.timestamp = timestamp
    }
}

public struct AdvisorVerdict: Equatable, Sendable {
    public var ready: Bool = false
    public var sampleCount: Int = 0
    public var redLine: Int = 0
    public var suggestMin: Int = 0
    public var suggestMax: Int = 0
    public var bestPeakBps: Int64 = 0

    public init(
        ready: Bool = false,
        sampleCount: Int = 0,
        redLine: Int = 0,
        suggestMin: Int = 0,
        suggestMax: Int = 0,
        bestPeakBps: Int64 = 0
    ) {
        self.ready = ready
        self.sampleCount = sampleCount
        self.redLine = redLine
        self.suggestMin = suggestMin
        self.suggestMax = suggestMax
        self.bestPeakBps = bestPeakBps
    }
}

/// Passive Risk Advisor engine: decay by age, prioritize failure memory (redline), cold-start guard.
public enum AdvisorEngine {
    public static let minSamples = 3
    public static let freshDays = 7
    public static let maxDays = 30
    public static let floorThreads = 16

    private struct Merged {
        var peakBps: Int64 = 0
        var stalled: Bool = false
        var completed: Bool = false
        var fresh: Int = 0
    }

    public static func adviseFor(samples: [AdvisorSample], panKind: PanKind, now: Date = Date()) -> AdvisorVerdict {
        let maxAge = TimeInterval(maxDays) * 86400
        let filtered = samples.filter { s in
            guard s.panKind == panKind else { return false }
            let age = max(0, now.timeIntervalSince(s.timestamp))
            return age <= maxAge
        }
        return advise(samples: filtered, now: now)
    }

    public static func advise(samples: [AdvisorSample], now: Date = Date()) -> AdvisorVerdict {
        var v = AdvisorVerdict()
        v.sampleCount = samples.count
        v.ready = samples.count >= minSamples
        guard v.ready else { return v }

        let freshWindow = TimeInterval(freshDays) * 86400
        var byThreads: [Int: Merged] = [:]
        for s in samples where s.threads >= 1 {
            var m = byThreads[s.threads] ?? Merged()
            if s.peakBps > m.peakBps { m.peakBps = s.peakBps }
            if s.stalled { m.stalled = true }
            if s.completed { m.completed = true }
            if now.timeIntervalSince(s.timestamp) <= freshWindow { m.fresh += 1 }
            byThreads[s.threads] = m
        }

        // Redline = smallest thread count where stall occurred
        var redLine = 0
        for (t, m) in byThreads where m.stalled {
            if redLine == 0 || t < redLine { redLine = t }
        }
        v.redLine = redLine

        // Pick highest peak speed among non-stalled completed tiers
        var suggest = 0
        var suggestBps: Int64 = -1
        var suggestFresh = -1
        for (t, m) in byThreads where !m.stalled && m.completed {
            if m.peakBps > suggestBps || (m.peakBps == suggestBps && m.fresh > suggestFresh) {
                suggestBps = m.peakBps
                suggest = t
                suggestFresh = m.fresh
            }
        }

        if suggest > 0 {
            if redLine > 0 && suggest >= redLine {
                let under = byThreads
                    .filter { !$0.value.stalled && $0.value.completed && $0.key < redLine }
                    .max { $0.key < $1.key }
                if let under {
                    suggest = under.key
                    suggestBps = under.value.peakBps
                } else {
                    suggest = max(floorThreads, redLine / 2)
                    suggestBps = -1
                }
            }
        } else if redLine > 0 {
            suggest = max(floorThreads, redLine / 2)
        }

        v.suggestMax = suggest
        v.suggestMin = suggest > 0 ? max(floorThreads, suggest / 2) : 0
        v.bestPeakBps = max(0, suggestBps)
        return v
    }
}
