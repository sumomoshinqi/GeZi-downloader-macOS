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
import CryptoKit
import Security

/// Fixed-width unsigned 256-bit integer (little-endian 4 x UInt64 limbs)
/// for zero-dependency secp256k1 elliptic curve arithmetic on macOS.
public struct UInt256: Equatable, Comparable, Sendable {
    public var w0: UInt64
    public var w1: UInt64
    public var w2: UInt64
    public var w3: UInt64

    public static let zero = UInt256(0, 0, 0, 0)
    public static let one = UInt256(1, 0, 0, 0)
    public static let two = UInt256(2, 0, 0, 0)
    public static let three = UInt256(3, 0, 0, 0)
    public static let seven = UInt256(7, 0, 0, 0)

    public init(_ w0: UInt64, _ w1: UInt64, _ w2: UInt64, _ w3: UInt64) {
        self.w0 = w0
        self.w1 = w1
        self.w2 = w2
        self.w3 = w3
    }

    public init?(bigEndianBytes bytes: [UInt8]) {
        guard bytes.count == 32 else { return nil }
        func readU64(_ offset: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in 0..<8 {
                v = (v << 8) | UInt64(bytes[offset + i])
            }
            return v
        }
        self.w3 = readU64(0)
        self.w2 = readU64(8)
        self.w1 = readU64(16)
        self.w0 = readU64(24)
    }

    public init?(hex: String) {
        let s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count == 64 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(32)
        var idx = s.startIndex
        for _ in 0..<32 {
            let next = s.index(idx, offsetBy: 2)
            guard let b = UInt8(s[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        self.init(bigEndianBytes: bytes)
    }

    public var isZero: Bool {
        w0 == 0 && w1 == 0 && w2 == 0 && w3 == 0
    }

    public var isOdd: Bool {
        (w0 & 1) == 1
    }

    public func bit(at index: Int) -> Bool {
        let limb = index >> 6
        let shift = index & 63
        let val: UInt64
        switch limb {
        case 0: val = w0
        case 1: val = w1
        case 2: val = w2
        case 3: val = w3
        default: return false
        }
        return ((val >> shift) & 1) == 1
    }

    public func toBigEndianBytes() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        let limbs = [w3, w2, w1, w0]
        for (i, v) in limbs.enumerated() {
            for j in 0..<8 {
                out[i * 8 + (7 - j)] = UInt8(truncatingIfNeeded: v >> (j * 8))
            }
        }
        return out
    }

    public func toHex() -> String {
        toBigEndianBytes().map { String(format: "%02x", $0) }.joined()
    }

    public static func < (lhs: UInt256, rhs: UInt256) -> Bool {
        if lhs.w3 != rhs.w3 { return lhs.w3 < rhs.w3 }
        if lhs.w2 != rhs.w2 { return lhs.w2 < rhs.w2 }
        if lhs.w1 != rhs.w1 { return lhs.w1 < rhs.w1 }
        return lhs.w0 < rhs.w0
    }

    /// Raw 256-bit addition returning (sum, carryOut).
    public static func add(_ a: UInt256, _ b: UInt256) -> (UInt256, Bool) {
        let (r0, c0) = a.w0.addingReportingOverflow(b.w0)
        let (r1a, c1a) = a.w1.addingReportingOverflow(b.w1)
        let (r1, c1b) = r1a.addingReportingOverflow(c0 ? 1 : 0)
        let c1 = c1a || c1b
        let (r2a, c2a) = a.w2.addingReportingOverflow(b.w2)
        let (r2, c2b) = r2a.addingReportingOverflow(c1 ? 1 : 0)
        let c2 = c2a || c2b
        let (r3a, c3a) = a.w3.addingReportingOverflow(b.w3)
        let (r3, c3b) = r3a.addingReportingOverflow(c2 ? 1 : 0)
        return (UInt256(r0, r1, r2, r3), c3a || c3b)
    }

    /// Raw 256-bit subtraction returning (diff, borrowOut).
    public static func sub(_ a: UInt256, _ b: UInt256) -> (UInt256, Bool) {
        let (r0, b0) = a.w0.subtractingReportingOverflow(b.w0)
        let (r1a, b1a) = a.w1.subtractingReportingOverflow(b.w1)
        let (r1, b1b) = r1a.subtractingReportingOverflow(b0 ? 1 : 0)
        let b1 = b1a || b1b
        let (r2a, b2a) = a.w2.subtractingReportingOverflow(b.w2)
        let (r2, b2b) = r2a.subtractingReportingOverflow(b1 ? 1 : 0)
        let b2 = b2a || b2b
        let (r3a, b3a) = a.w3.subtractingReportingOverflow(b.w3)
        let (r3, b3b) = r3a.subtractingReportingOverflow(b2 ? 1 : 0)
        return (UInt256(r0, r1, r2, r3), b3a || b3b)
    }

    public func shiftedRight1() -> UInt256 {
        UInt256(
            (w0 >> 1) | ((w1 & 1) << 63),
            (w1 >> 1) | ((w2 & 1) << 63),
            (w2 >> 1) | ((w3 & 1) << 63),
            w3 >> 1
        )
    }

    public static func mod(_ a: UInt256, _ m: UInt256) -> UInt256 {
        var r = a
        while r >= m {
            r = sub(r, m).0
        }
        return r
    }

    public static func addMod(_ a: UInt256, _ b: UInt256, _ m: UInt256) -> UInt256 {
        let x = a >= m ? mod(a, m) : a
        let y = b >= m ? mod(b, m) : b
        let (s, carry) = add(x, y)
        if carry || s >= m {
            return sub(s, m).0
        }
        return s
    }

    public static func subMod(_ a: UInt256, _ b: UInt256, _ m: UInt256) -> UInt256 {
        let x = a >= m ? mod(a, m) : a
        let y = b >= m ? mod(b, m) : b
        if x >= y {
            return sub(x, y).0
        } else {
            let diff = sub(y, x).0
            return sub(m, diff).0
        }
    }

    public static func mulMod(_ a: UInt256, _ b: UInt256, _ m: UInt256) -> UInt256 {
        let x = a >= m ? mod(a, m) : a
        let y = b >= m ? mod(b, m) : b
        var res = UInt256.zero
        for bitIdx in stride(from: 255, through: 0, by: -1) {
            res = addMod(res, res, m)
            if y.bit(at: bitIdx) {
                res = addMod(res, x, m)
            }
        }
        return res
    }

    public static func powMod(_ base: UInt256, _ exp: UInt256, _ m: UInt256) -> UInt256 {
        var result = UInt256.one
        var b = base >= m ? mod(base, m) : base
        for bitIdx in 0..<256 {
            if exp.bit(at: bitIdx) {
                result = mulMod(result, b, m)
            }
            b = mulMod(b, b, m)
        }
        return result
    }

    /// Modular inverse for prime modulus `m` via Fermat's Little Theorem: a^(m - 2) mod m.
    public static func invModPrime(_ a: UInt256, _ m: UInt256) -> UInt256 {
        let exp = sub(m, .two).0
        return powMod(a, exp, m)
    }
}

/// Result of Aliyun Drive secp256k1 device session signing.
public struct AliyunSignatureResult: Equatable, Sendable {
    /// Compact 130-char hex signature: r(64 hex) + s(64 hex) + recovery(2 hex).
    public let signature: String
    /// Uncompressed 130-char hex public key: "04" + x(64 hex) + y(64 hex).
    public let publicKey: String

    public init(signature: String, publicKey: String) {
        self.signature = signature
        self.publicKey = publicKey
    }
}

/// Pure Swift secp256k1 implementation for Aliyun Drive Web Device Session Signing.
/// Implements deterministic RFC 6979 ECDSA signing, verification, and public key recovery
/// with zero third-party dependencies.
public enum AliyunSignature {
    /// Fixed Aliyun Drive web appId prefix for signature digest.
    public static let appId = "5dde4e1bdf9e4966b387ba58f4b3fdc3"

    // secp256k1 domain parameters
    private static let P = UInt256(hex: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F")!
    private static let N = UInt256(hex: "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141")!
    private static let Gx = UInt256(hex: "79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798")!
    private static let Gy = UInt256(hex: "483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8")!
    private static let halfN = N.shiftedRight1()
    /// (P + 1) / 4 for modular square root since P ≡ 3 (mod 4)
    private static let sqrtExp = UInt256(hex: "3FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFBFFFFF0C")!

    private struct AffinePoint: Equatable {
        let x: UInt256
        let y: UInt256
        let isInfinity: Bool

        static let infinity = AffinePoint(x: .zero, y: .zero, isInfinity: true)
        static let generator = AffinePoint(x: AliyunSignature.Gx, y: AliyunSignature.Gy, isInfinity: false)
    }

    private struct JacobianPoint {
        let x: UInt256
        let y: UInt256
        let z: UInt256

        static let infinity = JacobianPoint(x: .one, y: .one, z: .zero)
        var isInfinity: Bool { z.isZero }

        init(x: UInt256, y: UInt256, z: UInt256) {
            self.x = x
            self.y = y
            self.z = z
        }

        init(_ p: AffinePoint) {
            if p.isInfinity {
                self = .infinity
            } else {
                self.x = p.x
                self.y = p.y
                self.z = .one
            }
        }

        func toAffine() -> AffinePoint {
            guard !isInfinity else { return .infinity }
            let zInv = UInt256.invModPrime(z, P)
            let zInv2 = UInt256.mulMod(zInv, zInv, P)
            let zInv3 = UInt256.mulMod(zInv2, zInv, P)
            let ax = UInt256.mulMod(x, zInv2, P)
            let ay = UInt256.mulMod(y, zInv3, P)
            return AffinePoint(x: ax, y: ay, isInfinity: false)
        }
    }

    private static func pointDouble(_ p: JacobianPoint) -> JacobianPoint {
        if p.isInfinity || p.y.isZero { return .infinity }
        // For a = 0 (secp256k1):
        // S = 4*X*Y^2, M = 3*X^2
        // X' = M^2 - 2*S
        // Y' = M*(S - X') - 8*Y^4
        // Z' = 2*Y*Z
        let y2 = UInt256.mulMod(p.y, p.y, P)
        let xy2 = UInt256.mulMod(p.x, y2, P)
        let s2 = UInt256.addMod(xy2, xy2, P)
        let s = UInt256.addMod(s2, s2, P) // 4*X*Y^2

        let x2 = UInt256.mulMod(p.x, p.x, P)
        let m = UInt256.addMod(UInt256.addMod(x2, x2, P), x2, P) // 3*X^2

        let m2 = UInt256.mulMod(m, m, P)
        let twoS = UInt256.addMod(s, s, P)
        let x3 = UInt256.subMod(m2, twoS, P)

        let y4 = UInt256.mulMod(y2, y2, P)
        let y4_2 = UInt256.addMod(y4, y4, P)
        let y4_4 = UInt256.addMod(y4_2, y4_2, P)
        let y4_8 = UInt256.addMod(y4_4, y4_4, P)

        let y3 = UInt256.subMod(UInt256.mulMod(m, UInt256.subMod(s, x3, P), P), y4_8, P)
        let yz = UInt256.mulMod(p.y, p.z, P)
        let z3 = UInt256.addMod(yz, yz, P)
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    private static func pointAdd(_ p: JacobianPoint, _ q: JacobianPoint) -> JacobianPoint {
        if p.isInfinity { return q }
        if q.isInfinity { return p }

        let z1z1 = UInt256.mulMod(p.z, p.z, P)
        let z2z2 = UInt256.mulMod(q.z, q.z, P)
        let u1 = UInt256.mulMod(p.x, z2z2, P)
        let u2 = UInt256.mulMod(q.x, z1z1, P)
        let s1 = UInt256.mulMod(p.y, UInt256.mulMod(q.z, z2z2, P), P)
        let s2 = UInt256.mulMod(q.y, UInt256.mulMod(p.z, z1z1, P), P)

        if u1 == u2 {
            if s1 == s2 {
                return pointDouble(p)
            } else {
                return .infinity
            }
        }

        let h = UInt256.subMod(u2, u1, P)
        let r = UInt256.subMod(s2, s1, P)
        let h2 = UInt256.mulMod(h, h, P)
        let h3 = UInt256.mulMod(h2, h, P)
        let u1h2 = UInt256.mulMod(u1, h2, P)

        let r2 = UInt256.mulMod(r, r, P)
        let twoU1H2 = UInt256.addMod(u1h2, u1h2, P)
        let x3 = UInt256.subMod(UInt256.subMod(r2, h3, P), twoU1H2, P)
        let y3 = UInt256.subMod(
            UInt256.mulMod(r, UInt256.subMod(u1h2, x3, P), P),
            UInt256.mulMod(s1, h3, P),
            P
        )
        let z3 = UInt256.mulMod(UInt256.mulMod(p.z, q.z, P), h, P)
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    private static func scalarMultiply(_ k: UInt256, _ point: AffinePoint) -> AffinePoint {
        if k.isZero || point.isInfinity { return .infinity }
        var result = JacobianPoint.infinity
        let addend = JacobianPoint(point)
        for bitIdx in stride(from: 255, through: 0, by: -1) {
            if !result.isInfinity {
                result = pointDouble(result)
            }
            if k.bit(at: bitIdx) {
                result = pointAdd(result, addend)
            }
        }
        return result.toAffine()
    }

    /// Generates a cryptographically secure 64-char hex private key `1 <= d < N`.
    public static func newPrivateKeyHex() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        while true {
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            if status != errSecSuccess {
                for i in 0..<32 { bytes[i] = UInt8.random(in: 0...255) }
            }
            if let d = UInt256(bigEndianBytes: bytes), !d.isZero, d < N {
                return d.toHex()
            }
        }
    }

    /// Derives uncompressed public key `"04" + x(64 hex) + y(64 hex)`.
    public static func derivePublicKeyHex(privateKeyHex: String) throws -> String {
        let d = try requirePrivateKey(privateKeyHex)
        let pub = scalarMultiply(d, .generator)
        guard !pub.isInfinity else {
            throw PanApiError("阿里设备公钥推导失败。")
        }
        return "04" + pub.x.toHex() + pub.y.toHex()
    }

    /// Computes SHA-256 digest of `"{appId}:{deviceId}:{userId}:{nonce}"`.
    public static func digest(deviceId: String, userId: String, nonce: Int = 0) -> [UInt8] {
        let message = "\(appId):\(deviceId):\(userId):\(nonce)"
        let hash = SHA256.hash(data: Data(message.utf8))
        return Array(hash)
    }

    /// RFC 6979 deterministic nonce `k` using HMAC-SHA256.
    private static func rfc6979GenerateK(privateKeyBytes: [UInt8], digestBytes: [UInt8]) -> UInt256 {
        func hmac(_ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
            let symKey = SymmetricKey(data: key)
            let mac = HMAC<SHA256>.authenticationCode(for: data, using: symKey)
            return Array(mac)
        }

        // Reduce digest modulo N per RFC 6979 section 2.3.2 / 2.3.4
        let zVal = UInt256.mod(UInt256(bigEndianBytes: digestBytes)!, N)
        let h1 = zVal.toBigEndianBytes()

        var v = [UInt8](repeating: 0x01, count: 32)
        var k = [UInt8](repeating: 0x00, count: 32)

        k = hmac(k, v + [0x00] + privateKeyBytes + h1)
        v = hmac(k, v)
        k = hmac(k, v + [0x01] + privateKeyBytes + h1)
        v = hmac(k, v)

        while true {
            v = hmac(k, v)
            if let candidate = UInt256(bigEndianBytes: v), !candidate.isZero, candidate < N {
                return candidate
            }
            k = hmac(k, v + [0x00])
            v = hmac(k, v)
        }
    }

    /// Computes Aliyun Drive device session signature (`r || s || recovery`, 130 lowercase hex).
    public static func sign(
        privateKeyHex: String,
        deviceId: String,
        userId: String,
        nonce: Int = 0
    ) throws -> AliyunSignatureResult {
        let d = try requirePrivateKey(privateKeyHex)
        guard !deviceId.isEmpty else {
            throw PanApiError("阿里设备 ID 不能为空。")
        }
        guard !userId.isEmpty else {
            throw PanApiError("阿里账号 user_id 不能为空。")
        }

        let pub = scalarMultiply(d, .generator)
        guard !pub.isInfinity else {
            throw PanApiError("阿里设备公钥推导失败。")
        }

        let digestBytes = digest(deviceId: deviceId, userId: userId, nonce: nonce)
        let e = UInt256.mod(UInt256(bigEndianBytes: digestBytes)!, N)

        let k = rfc6979GenerateK(privateKeyBytes: d.toBigEndianBytes(), digestBytes: digestBytes)
        let pointR = scalarMultiply(k, .generator)
        guard !pointR.isInfinity else {
            throw PanApiError("阿里设备签名点 R 无效。")
        }

        let r = UInt256.mod(pointR.x, N)
        guard !r.isZero else {
            throw PanApiError("阿里设备签名 r 为 0。")
        }

        let kInv = UInt256.invModPrime(k, N)
        let rd = UInt256.mulMod(r, d, N)
        let ePlusRd = UInt256.addMod(e, rd, N)
        var s = UInt256.mulMod(kInv, ePlusRd, N)
        guard !s.isZero else {
            throw PanApiError("阿里设备签名 s 为 0。")
        }

        var recovery = (pointR.y.isOdd ? 1 : 0) | (pointR.x >= N ? 2 : 0)

        // Normalize to low-S canonical form
        if s > halfN {
            s = UInt256.sub(N, s).0
            recovery ^= 1
        }

        let sigHex = r.toHex() + s.toHex() + String(format: "%02x", recovery)
        let pubHex = "04" + pub.x.toHex() + pub.y.toHex()
        return AliyunSignatureResult(signature: sigHex, publicKey: pubHex)
    }

    /// Verifies compact signature against uncompressed public key and digest.
    public static func verify(signatureHex: String, publicKeyHex: String, digestBytes: [UInt8]) -> Bool {
        guard signatureHex.count == 130, publicKeyHex.count == 130, publicKeyHex.hasPrefix("04") else {
            return false
        }
        let rHex = String(signatureHex.prefix(64))
        let sHex = String(signatureHex.dropFirst(64).prefix(64))
        let qxHex = String(publicKeyHex.dropFirst(2).prefix(64))
        let qyHex = String(publicKeyHex.dropFirst(66).prefix(64))

        guard let r = UInt256(hex: rHex),
              let s = UInt256(hex: sHex),
              let qx = UInt256(hex: qxHex),
              let qy = UInt256(hex: qyHex),
              !r.isZero, r < N, !s.isZero, s < N,
              let eRaw = UInt256(bigEndianBytes: digestBytes)
        else { return false }

        let e = UInt256.mod(eRaw, N)
        let w = UInt256.invModPrime(s, N)
        let u1 = UInt256.mulMod(e, w, N)
        let u2 = UInt256.mulMod(r, w, N)

        let p1 = JacobianPoint(scalarMultiply(u1, .generator))
        let p2 = JacobianPoint(scalarMultiply(u2, AffinePoint(x: qx, y: qy, isInfinity: false)))
        let sum = pointAdd(p1, p2).toAffine()
        guard !sum.isInfinity else { return false }
        return UInt256.mod(sum.x, N) == r
    }

    /// Recovers uncompressed public key hex from `(r, s, recovery)` and digest.
    public static func recoverPublicKeyHex(signatureHex: String, digestBytes: [UInt8]) throws -> String {
        guard signatureHex.count == 130 else {
            throw PanApiError("签名长度必须为 130 hex。")
        }
        let rHex = String(signatureHex.prefix(64))
        let sHex = String(signatureHex.dropFirst(64).prefix(64))
        let recHex = String(signatureHex.dropFirst(128).prefix(2))

        guard let r = UInt256(hex: rHex),
              let s = UInt256(hex: sHex),
              let recovery = Int(recHex, radix: 16),
              let eRaw = UInt256(bigEndianBytes: digestBytes)
        else {
            throw PanApiError("无法解析签名参数。")
        }

        var x = r
        if (recovery & 2) != 0 {
            let (added, carry) = UInt256.add(x, N)
            guard !carry, added < P else { throw PanApiError("recovery 的 x 超出域范围。") }
            x = added
        }
        guard x < P else { throw PanApiError("recovery 的 x 超出域范围。") }

        let x2 = UInt256.mulMod(x, x, P)
        let x3 = UInt256.mulMod(x2, x, P)
        let alpha = UInt256.addMod(x3, .seven, P)
        let beta = UInt256.powMod(alpha, sqrtExp, P)
        guard UInt256.mulMod(beta, beta, P) == alpha else {
            throw PanApiError("recovery 的 x 不在曲线上。")
        }

        let y = ((beta.isOdd ? 1 : 0) == (recovery & 1)) ? beta : UInt256.subMod(P, beta, P)
        let pointR = AffinePoint(x: x, y: y, isInfinity: false)

        let e = UInt256.mod(eRaw, N)
        let rInv = UInt256.invModPrime(r, N)
        let sR = scalarMultiply(s, pointR)
        let eG = scalarMultiply(e, .generator)
        let negEG = eG.isInfinity ? AffinePoint.infinity : AffinePoint(x: eG.x, y: UInt256.subMod(P, eG.y, P), isInfinity: false)

        let diff = pointAdd(JacobianPoint(sR), JacobianPoint(negEG)).toAffine()
        let pub = scalarMultiply(rInv, diff)
        guard !pub.isInfinity else {
            throw PanApiError("公钥恢复失败。")
        }
        return "04" + pub.x.toHex() + pub.y.toHex()
    }

    /// Self-check verifying key generation, signing, ECDSA verification, and recovery ID round-trip.
    public static func selfCheck() -> (ok: Bool, detail: String) {
        do {
            let d = newPrivateKeyHex()
            let pubHex = try derivePublicKeyHex(privateKeyHex: d)
            let deviceId = "00112233445566778899aabbccddeeff"
            let userId = "0123456789abcdef0123456789abcdef"

            let result = try sign(privateKeyHex: d, deviceId: deviceId, userId: userId, nonce: 0)
            guard result.signature.count == 130 else {
                return (false, "签名长度应为 130，实际 \(result.signature.count)")
            }
            guard result.publicKey == pubHex else {
                return (false, "Sign 返回的公钥与 derivePublicKeyHex 不一致")
            }

            let dig = digest(deviceId: deviceId, userId: userId, nonce: 0)
            guard verify(signatureHex: result.signature, publicKeyHex: pubHex, digestBytes: dig) else {
                return (false, "公钥验签失败")
            }

            let recovered = try recoverPublicKeyHex(signatureHex: result.signature, digestBytes: dig)
            guard recovered == pubHex else {
                return (false, "recovery id 恢复的公钥与原公钥不一致")
            }

            return (true, "签名 130 hex / 公钥验签通过 / recovery 恢复一致")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func requirePrivateKey(_ hex: String) throws -> UInt256 {
        guard let d = UInt256(hex: hex) else {
            throw PanApiError("阿里设备私钥格式无效（需 64 位十六进制）。")
        }
        guard !d.isZero, d < N else {
            throw PanApiError("阿里设备私钥超出曲线阶范围。")
        }
        return d
    }
}
