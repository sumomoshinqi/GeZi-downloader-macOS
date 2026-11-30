// swift-tools-version: 5.9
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

import PackageDescription

let package = Package(
    name: "GeZi",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GeZiCore", targets: ["GeZiCore"]),
        .library(name: "GeZiProviders", targets: ["GeZiProviders"]),
        .library(name: "GeZiDownloadEngine", targets: ["GeZiDownloadEngine"]),
        .executable(name: "GeZi", targets: ["GeZiApp"]),
        .executable(name: "gezi-probe", targets: ["GeZiProbe"]),
    ],
    targets: [
        .target(
            name: "GeZiCore",
            dependencies: [],
            path: "Sources/GeZiCore"
        ),
        .target(
            name: "GeZiProviders",
            dependencies: ["GeZiCore"],
            path: "Sources/GeZiProviders"
        ),
        .target(
            name: "GeZiDownloadEngine",
            dependencies: ["GeZiCore"],
            path: "Sources/GeZiDownloadEngine"
        ),
        .executableTarget(
            name: "GeZiProbe",
            dependencies: ["GeZiCore", "GeZiProviders", "GeZiDownloadEngine"],
            path: "Sources/GeZiProbe"
        ),
        .executableTarget(
            name: "GeZiApp",
            dependencies: ["GeZiCore", "GeZiProviders", "GeZiDownloadEngine"],
            path: "Sources/GeZiApp",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "GeZiTests",
            dependencies: ["GeZiCore", "GeZiProviders", "GeZiDownloadEngine"],
            path: "Tests/GeZiTests"
        ),
    ]
)
