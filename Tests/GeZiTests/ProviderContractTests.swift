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

import XCTest
import GeZiCore
import GeZiProviders

final class ProviderContractTests: XCTestCase {

    // MARK: - Quark Contract

    func testQuarkShareListAndTransferFreeDownload() async throws {
        let server = try MockHttpServer { req in
            switch req.path {
            case "/1/clouddrive/share/sharepage/token":
                return .json(["status": 200, "code": 0, "data": ["stoken": "st_quark_01"]])
            case "/1/clouddrive/share/sharepage/detail":
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "list": [
                            [
                                "fid": "f100",
                                "file_name": "demo.mp4",
                                "size": 102400,
                                "dir": false,
                                "share_fid_token": "tok_f100",
                                "md5": "0123456789abcdef0123456789abcdef",
                            ]
                        ]
                    ],
                    "metadata": ["_total": 1],
                ])
            case "/1/clouddrive/file/download":
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        [
                            "fid": "f100",
                            "file_name": "demo.mp4",
                            "size": 102400,
                            "download_url": "https://cdn.quark.test/demo.mp4",
                        ]
                    ],
                ])
            default:
                return .json(["status": 404, "message": "not found"], status: 404)
            }
        }
        defer { server.stop() }

        let client = QuarkClient(cookie: "__pus=p1; __puus=p2", kind: .quark, apiBase: server.baseUrl)
        let ref = PanShareRef(kind: .quark, shareId: "qshare001", passcode: "1234")
        let entries = try await client.listShare(shareRef: ref, parentFid: "0")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "demo.mp4")
        XCTAssertEqual(entries[0].token, "tok_f100")

        let links = try await client.getShareDownloadLinks(shareRef: ref, files: entries, transferFree: true)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links[0].downloadUrl, "https://cdn.quark.test/demo.mp4")
    }

    // MARK: - UC Drive Contract

    func testUcDriveUsesPostV2DetailAndCsrfHeader() async throws {
        let server = try MockHttpServer { req in
            switch req.path {
            case "/1/clouddrive/share/sharepage/token":
                return .json(["status": 200, "code": 0, "data": ["stoken": "st_uc_01"]])
            case "/1/clouddrive/share/sharepage/v2/detail":
                // UC MUST send POST with x-csrf-token matching ctoken cookie
                guard req.method == "POST", req.headers["x-csrf-token"] == "csrf_tok_abc" else {
                    return .json(["status": 400, "message": "missing csrf or wrong method"], status: 400)
                }
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "list": [
                            [
                                "fid": "uc_f1",
                                "file_name": "uc_doc.pdf",
                                "size": 4096,
                                "dir": false,
                                "share_fid_token": "uc_tok1",
                            ]
                        ]
                    ],
                    "metadata": ["_total": 1],
                ])
            default:
                return .json(["status": 404], status: 404)
            }
        }
        defer { server.stop() }

        let client = UcDriveClient(cookie: "__pus=1; __puus=2; ctoken=csrf_tok_abc", apiBase: server.baseUrl)
        let ref = PanShareRef(kind: .uc, shareId: "ucshare001")
        let entries = try await client.listShare(shareRef: ref, parentFid: "0")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "uc_doc.pdf")
        XCTAssertTrue(UcDriveClient.looksLikeCompleteUcCookie("__pus=1; __puus=2"))
        XCTAssertFalse(UcDriveClient.looksLikeCompleteUcCookie("__pus=1"))
    }

    // MARK: - Aliyun Drive Contract

    func testAliyunShareListMapsContentHashToSha1AndUsesDeviceSession() async throws {
        let server = try MockHttpServer { req in
            switch req.path {
            case "/v2/account/token":
                return .json([
                    "access_token": "ali_access_1234567890",
                    "refresh_token": "ali_refresh_rotated_1234567890",
                    "expires_in": 7200,
                    "default_drive_id": "drive_backup_1",
                    "resource_drive_id": "drive_res_1",
                    "user_id": "u_ali_1",
                    "nick_name": "AliTester",
                ])
            case "/v2/user/get":
                return .json([
                    "user_id": "u_ali_1",
                    "nick_name": "AliTester",
                    "default_drive_id": "drive_backup_1",
                    "resource_drive_id": "drive_res_1",
                    "avatar": "",
                ])
            case "/v2/user/driveMigrate":
                return .json([
                    "resource_drive_id": "drive_res_1",
                    "backup_drive_id": "drive_backup_1",
                ])
            case "/users/v1/users/device/create_session":
                guard req.headers["x-signature"]?.count == 130,
                      req.headers["x-device-id"]?.isEmpty == false else {
                    return .json(["code": "InvalidSignature"], status: 400)
                }
                return .json(["result": true, "success": true])
            case "/v2/share_link/get_share_token":
                return .json(["share_token": "st_ali_999"])
            case "/adrive/v2/file/list_by_share":
                guard req.headers["x-share-token"] == "st_ali_999" else {
                    return .json(["code": "ShareLinkTokenInvalid"], status: 401)
                }
                return .json([
                    "items": [
                        [
                            "file_id": "ali_f1",
                            "name": "movie.mkv",
                            "size": 819200,
                            "type": "file",
                            "content_hash": "a94a8fe5ccb19ba61c4c0873d391e987982fbbd3",
                        ]
                    ],
                    "next_marker": "",
                ])
            default:
                return .json(["code": "NotFound"], status: 404)
            }
        }
        defer { server.stop() }

        let client = AliyunClient(
            refreshToken: "initial_refresh_token_1234567890",
            apiBase: server.baseUrl,
            authBase: server.baseUrl,
            openAuthBase: server.baseUrl,
            userBase: server.baseUrl
        )
        let (ok, nick) = await client.validate()
        XCTAssertTrue(ok)
        XCTAssertEqual(nick, "AliTester")

        let ref = PanShareRef(kind: .aliyun, shareId: "aliShareId01")
        let items = try await client.listShare(shareRef: ref, parentFid: "0")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "movie.mkv")
        // Aliyun content_hash MUST be placed into sha1 (NOT md5)!
        XCTAssertEqual(items[0].sha1, "a94a8fe5ccb19ba61c4c0873d391e987982fbbd3")
        XCTAssertNil(items[0].md5)
    }

    // MARK: - Xunlei Drive Contract

    func testXunleiShareDetailAndPassCodeTokenFlow() async throws {
        // Construct a minimal JWT carrying aud + sub
        let hdr = Data("{\"alg\":\"none\"}".utf8).base64EncodedString()
        let payload = Data("{\"aud\":\"Xqp0kJBXWhwaTpB6\",\"sub\":\"xl_user_42\"}".utf8).base64EncodedString()
        let fakeJwt = "\(hdr).\(payload).sig"

        let server = try MockHttpServer { req in
            switch req.path {
            case "/drive/v1/share":
                return .json([
                    "share_status": "OK",
                    "pass_code_token": "pct_ok_777",
                    "files": [
                        [
                            "id": "xl_f1",
                            "name": "archive.zip",
                            "size": "20480",
                            "kind": "drive#file",
                        ]
                    ],
                    "next_page_token": "",
                ])
            case "/drive/v1/share/detail":
                guard req.query.contains("pass_code_token=pct_ok_777") else {
                    return .json(["error": "missing_pass_code_token"], status: 400)
                }
                return .json([
                    "files": [
                        [
                            "id": "xl_sub1",
                            "name": "inside.txt",
                            "size": "512",
                            "kind": "drive#file",
                        ]
                    ],
                    "next_page_token": "",
                ])
            default:
                return .json(["error": "not_found"], status: 404)
            }
        }
        defer { server.stop() }

        let client = XunleiClient(
            panToken: fakeJwt,
            captchaToken: "cap_valid_001",
            deviceId: "0123456789abcdef0123456789abcdef",
            apiBase: server.baseUrl,
            authBase: server.baseUrl
        )
        let ref = PanShareRef(kind: .xunlei, shareId: "VNtestShare01", passcode: "1234")
        let rootItems = try await client.listShare(shareRef: ref, parentFid: "0")
        XCTAssertEqual(rootItems.count, 1)
        XCTAssertEqual(rootItems[0].name, "archive.zip")

        // Subfolder listing must forward cached pass_code_token!
        let subItems = try await client.listShare(shareRef: ref, parentFid: "folder_id_9")
        XCTAssertEqual(subItems.count, 1)
        XCTAssertEqual(subItems[0].name, "inside.txt")
    }
}
