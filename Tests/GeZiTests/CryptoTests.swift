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

final class CryptoTests: XCTestCase {

    func testAliyunSecp256k1SelfCheckAndDeterminism() throws {
        let check = AliyunSignature.selfCheck()
        XCTAssertTrue(check.ok, "Built-in secp256k1 sign/verify/recover self-check failed: \(check.detail)")

        let privKey = "1111111111111111111111111111111111111111111111111111111111111111"
        let res1 = try AliyunSignature.sign(privateKeyHex: privKey, deviceId: "device-01", userId: "user-01", nonce: 0)
        let res2 = try AliyunSignature.sign(privateKeyHex: privKey, deviceId: "device-01", userId: "user-01", nonce: 0)

        // RFC 6979 deterministic ECDSA must produce identical 130-char (65-byte) signatures
        XCTAssertEqual(res1.signature.count, 130)
        XCTAssertEqual(res1.signature, res2.signature)

        let pub = res1.publicKey
        XCTAssertTrue(pub.hasPrefix("04"))
        XCTAssertEqual(pub.count, 130)
        let digestBytes = AliyunSignature.digest(deviceId: "device-01", userId: "user-01", nonce: 0)
        XCTAssertTrue(AliyunSignature.verify(signatureHex: res1.signature, publicKeyHex: pub, digestBytes: digestBytes))
        XCTAssertEqual(try AliyunSignature.recoverPublicKeyHex(signatureHex: res1.signature, digestBytes: digestBytes), pub)
    }

    func testXunleiProtocolSignaturesAndRecordRoundTrip() {
        let devId = "0123456789abcdef0123456789abcdef"
        let sign = XunleiProtocol.deviceSign(deviceId: devId)
        XCTAssertEqual(sign.count, 71) // "div101." (7) + 32 + 32
        XCTAssertTrue(sign.hasPrefix("div101.\(devId)"))

        let cap = XunleiProtocol.captchaSign(deviceId: devId, timestamp: "1700000000000")
        XCTAssertTrue(cap.hasPrefix("1."))
        XCTAssertEqual(cap.count, 34) // "1." + 32 hex md5

        let encoded = XunleiProtocol.buildRecord(
            accessToken: "at_value_1234567890",
            refreshToken: "rt_value_1234567890",
            sub: "uid9988",
            deviceId: devId,
            captchaToken: "cap_tok_999"
        )
        let parsed = XunleiProtocol.parseRecord(encoded)
        XCTAssertEqual(parsed?.accessToken, "at_value_1234567890")
        XCTAssertEqual(parsed?.refreshToken, "rt_value_1234567890")
        XCTAssertEqual(parsed?.sub, "uid9988")
        XCTAssertEqual(parsed?.deviceId, devId)
        XCTAssertEqual(parsed?.captchaToken, "cap_tok_999")

        // Normalize div101.<64hex> cookie deviceid -> first 32 chars
        XCTAssertEqual(
            XunleiProtocol.normalizeCookieDeviceId("div101.\(devId)aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
            devId
        )

        // JS expires_at parsing (both ISO8601 and Chinese timezone parenthetical form)
        XCTAssertNotNil(XunleiProtocol.parseJsExpiresAt("2026-11-15T13:06:05.000Z"))
        XCTAssertNotNil(XunleiProtocol.parseJsExpiresAt("Sun Nov 15 2026 13:06:05 GMT+0800 (中国标准时间)"))
    }

    func testSecretProtectorRoundTrip() {
        let secret = "__pus=abc123; __puus=verySecretTokenValue999"
        let protected = SecretProtector.protect(secret)
        XCTAssertTrue(SecretProtector.isProtected(protected))
        XCTAssertNotEqual(protected, secret)
        XCTAssertEqual(SecretProtector.unprotect(protected), secret)
        // Legacy plaintext passthrough
        XCTAssertEqual(SecretProtector.unprotect("plain_value"), "plain_value")
    }
}
