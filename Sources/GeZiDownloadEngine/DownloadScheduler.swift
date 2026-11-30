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

/// Global download concurrency scheduler managing max concurrent tasks and per-pan budgets.
public actor DownloadScheduler {
    private var maxConcurrentTasks: Int
    private var runningIds: Set<UUID> = []
    private var waiters: [(id: UUID, cont: CheckedContinuation<Void, Never>)] = []

    public init(maxConcurrentTasks: Int = 3) {
        self.maxConcurrentTasks = max(1, min(16, maxConcurrentTasks))
    }

    public func updateMaxConcurrentTasks(_ count: Int) {
        maxConcurrentTasks = max(1, min(16, count))
        wakeWaiters()
    }

    public func acquireSlot(for id: UUID) async {
        if runningIds.count < maxConcurrentTasks {
            runningIds.insert(id)
            return
        }
        await withCheckedContinuation { cont in
            waiters.append((id, cont))
        }
    }

    public func releaseSlot(for id: UUID) {
        runningIds.remove(id)
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: idx)
            entry.cont.resume()
        }
        wakeWaiters()
    }

    public var activeCount: Int { runningIds.count }

    private func wakeWaiters() {
        while runningIds.count < maxConcurrentTasks && !waiters.isEmpty {
            let next = waiters.removeFirst()
            runningIds.insert(next.id)
            next.cont.resume()
        }
    }
}
