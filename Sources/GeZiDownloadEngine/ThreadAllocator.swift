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

/// Allocates a cloud drive's connection budget proportionally by file size with floor protection
/// and water-filling slack redistribution (exact port of upstream `ThreadAllocator`).
public enum ThreadAllocator {
    public static let defaultBudget = 4096
    public static let minPerFile = 4

    public static func allocate(
        sizes: [Int64],
        perFileCap: Int,
        budget: Int = defaultBudget,
        minPerFile: Int = minPerFile,
        concurrency: Int = 1
    ) -> [Int] {
        let cap = max(1, perFileCap)
        let floorVal = min(cap, max(1, minPerFile))
        let n = sizes.count
        if n == 0 { return [] }
        if n == 1 { return [cap] }

        let k = max(1, concurrency)
        let waves = (n + k - 1) / k
        let effBudget = Int64(budget) * Int64(max(1, waves))

        let totalSize: Int64 = sizes.reduce(0) { $0 + max(0, $1) }
        if totalSize <= 0 {
            let even = Int(min(Int64(cap), max(Int64(floorVal), effBudget / Int64(n))))
            return Array(repeating: even, count: n)
        }

        var result = [Int](repeating: floorVal, count: n)
        for i in 0..<n {
            let share = sizes[i] > 0 ? Double(effBudget) * (Double(sizes[i]) / Double(totalSize)) : 0
            var t = Int(share.rounded())
            if t < floorVal { t = floorVal }
            if t > cap { t = cap }
            result[i] = t
        }

        // Trim rounding overshoot without dropping below floor
        var sum = result.reduce(Int64(0)) { $0 + Int64($1) }
        var guardCount = 0
        while sum > effBudget && guardCount < 100_000 {
            guardCount += 1
            var best = -1
            for i in 0..<n where result[i] > floorVal {
                if best < 0 || result[i] > result[best] { best = i }
            }
            if best < 0 { break }
            result[best] -= 1
            sum -= 1
        }

        // Water-filling: redistribute slack left by capped files proportionally to uncapped files
        for _ in 0..<64 {
            let used = result.reduce(Int64(0)) { $0 + Int64($1) }
            var slack = effBudget - used
            if slack <= 0 { break }

            let activeSize: Int64 = (0..<n).reduce(0) { acc, i in
                (sizes[i] > 0 && result[i] < cap) ? acc + sizes[i] : acc
            }
            if activeSize <= 0 { break }

            var progressed = false
            for i in 0..<n where sizes[i] > 0 && result[i] < cap {
                var add = (slack * sizes[i]) / activeSize
                if add <= 0 { continue }
                let room = Int64(cap - result[i])
                if add > room { add = room }
                result[i] += Int(add)
                progressed = true
            }
            if progressed { continue }

            // Distribute remaining single units to largest uncapped files
            for _ in 0..<n where slack > 0 {
                var best = -1
                for i in 0..<n where sizes[i] > 0 && result[i] < cap {
                    if best < 0 || sizes[i] > sizes[best] { best = i }
                }
                if best < 0 { break }
                result[best] += 1
                slack -= 1
            }
            break
        }

        return result
    }
}
