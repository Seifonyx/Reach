// The cryptography. On the iPhone it is Apple's CryptoKit. On Linux, where only tests run, OpenSSL's library stands in.
import Foundation
#if canImport(CryptoKit)
import CryptoKit

enum Crypt {
    static func random(_ n: Int) -> [UInt8] { var g = SystemRandomNumberGenerator(); return (0..<n).map { _ in UInt8.random(in: 0...255, using: &g) } }
    static func sha(_ d: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: d)) }
    static func hmac(_ k: [UInt8], _ d: [UInt8]) -> [UInt8] { Array(HMAC<SHA256>.authenticationCode(for: d, using: SymmetricKey(data: k))) }
}

/// A P-256 key pair. The public half travels as X and Y, 64 bytes.
struct KeyPair {
    private let key: P256.KeyAgreement.PrivateKey
    init() { key = .init() }
    init?(secret: [UInt8]) { guard let k = try? P256.KeyAgreement.PrivateKey(rawRepresentation: secret) else { return nil }; key = k }
    var secret: [UInt8] { Array(key.rawRepresentation) }
    var pub: [UInt8] { Array(key.publicKey.rawRepresentation) }
    /// SHA-256 of the shared point's X, or nil when the other key isn't a point on the curve.
    func agree(_ other: [UInt8]) -> [UInt8]? {
        guard let p = try? P256.KeyAgreement.PublicKey(rawRepresentation: other), let s = try? key.sharedSecretFromKeyAgreement(with: p) else { return nil }
        return s.withUnsafeBytes { Crypt.sha(Array($0)) }
    }
}

final class Gcm {
    private let key: SymmetricKey
    init(_ k: [UInt8]) { key = SymmetricKey(data: k) }
    func seal(_ n: UInt64, _ d: [UInt8], head: [UInt8]) -> [UInt8] {
        guard let nonce = try? AES.GCM.Nonce(data: number(n)), let b = try? AES.GCM.seal(d, using: key, nonce: nonce, authenticating: head) else { return [] }
        return Array(b.ciphertext) + Array(b.tag)
    }
    func open(_ n: UInt64, _ c: ArraySlice<UInt8>, head: [UInt8]) -> [UInt8]? {
        guard c.count >= 16, let nonce = try? AES.GCM.Nonce(data: number(n)),
              let b = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: c.dropLast(16), tag: c.suffix(16)),
              let d = try? AES.GCM.open(b, using: key, authenticating: head) else { return nil }
        return Array(d)
    }
}
#else
import Glibc
typealias P = OpaquePointer
@_silgen_name("RAND_bytes") func RAND_bytes(_ b: UnsafeMutablePointer<UInt8>, _ n: Int32) -> Int32
@_silgen_name("SHA256") func SHA256_(_ d: UnsafePointer<UInt8>, _ n: Int, _ o: UnsafeMutablePointer<UInt8>) -> P?
@_silgen_name("EVP_sha256") func EVP_sha256() -> P
@_silgen_name("HMAC") func HMAC_(_ m: P, _ k: UnsafePointer<UInt8>, _ kn: Int32, _ d: UnsafePointer<UInt8>, _ n: Int, _ o: UnsafeMutablePointer<UInt8>, _ on: UnsafeMutablePointer<UInt32>) -> P?
@_silgen_name("EC_KEY_new_by_curve_name") func EC_KEY_new(_ n: Int32) -> P
@_silgen_name("EC_KEY_generate_key") func EC_KEY_generate_key(_ k: P) -> Int32
@_silgen_name("EC_KEY_get0_group") func EC_KEY_get0_group(_ k: P) -> P
@_silgen_name("EC_KEY_get0_public_key") func EC_KEY_get0_public_key(_ k: P) -> P
@_silgen_name("EC_KEY_get0_private_key") func EC_KEY_get0_private_key(_ k: P) -> P
@_silgen_name("EC_KEY_set_private_key") func EC_KEY_set_private_key(_ k: P, _ b: P) -> Int32
@_silgen_name("EC_KEY_set_public_key") func EC_KEY_set_public_key(_ k: P, _ b: P) -> Int32
@_silgen_name("EC_POINT_new") func EC_POINT_new(_ g: P) -> P
@_silgen_name("EC_POINT_mul") func EC_POINT_mul(_ g: P, _ r: P, _ n: P, _ q: P?, _ m: P?, _ c: P?) -> Int32
@_silgen_name("EC_POINT_point2oct") func EC_POINT_point2oct(_ g: P, _ p: P, _ f: Int32, _ b: UnsafeMutablePointer<UInt8>, _ n: Int, _ c: P?) -> Int
@_silgen_name("EC_POINT_oct2point") func EC_POINT_oct2point(_ g: P, _ p: P, _ b: UnsafePointer<UInt8>, _ n: Int, _ c: P?) -> Int32
@_silgen_name("BN_bn2binpad") func BN_bn2binpad(_ b: P, _ o: UnsafeMutablePointer<UInt8>, _ n: Int32) -> Int32
@_silgen_name("BN_bin2bn") func BN_bin2bn(_ b: UnsafePointer<UInt8>, _ n: Int32, _ r: P?) -> P
@_silgen_name("ECDH_compute_key") func ECDH_compute_key(_ o: UnsafeMutablePointer<UInt8>, _ n: Int, _ p: P, _ k: P, _ kdf: P?) -> Int32
@_silgen_name("EVP_CIPHER_CTX_new") func CTX_new() -> P
@_silgen_name("EVP_CIPHER_CTX_free") func CTX_free(_ c: P)
@_silgen_name("EVP_CIPHER_CTX_ctrl") func CTX_ctrl(_ c: P, _ t: Int32, _ n: Int32, _ p: UnsafeMutableRawPointer?) -> Int32
@_silgen_name("EVP_aes_256_gcm") func EVP_aes_256_gcm() -> P
@_silgen_name("EVP_CipherInit_ex") func CipherInit(_ c: P, _ t: P?, _ e: P?, _ k: UnsafePointer<UInt8>?, _ iv: UnsafePointer<UInt8>?, _ enc: Int32) -> Int32
@_silgen_name("EVP_CipherUpdate") func CipherUpdate(_ c: P, _ o: UnsafeMutablePointer<UInt8>?, _ n: UnsafeMutablePointer<Int32>, _ i: UnsafePointer<UInt8>, _ l: Int32) -> Int32
@_silgen_name("EVP_CipherFinal_ex") func CipherFinal(_ c: P, _ o: UnsafeMutablePointer<UInt8>, _ n: UnsafeMutablePointer<Int32>) -> Int32

enum Crypt {
    static func random(_ n: Int) -> [UInt8] { var b = [UInt8](repeating: 0, count: n); precondition(RAND_bytes(&b, Int32(n)) == 1); return b }
    static func sha(_ d: [UInt8]) -> [UInt8] { var o = [UInt8](repeating: 0, count: 32); _ = SHA256_(d, d.count, &o); return o }
    static func hmac(_ k: [UInt8], _ d: [UInt8]) -> [UInt8] { var o = [UInt8](repeating: 0, count: 32); var n: UInt32 = 0; _ = HMAC_(EVP_sha256(), k, Int32(k.count), d, d.count, &o, &n); return o }
}
struct KeyPair {
    private let key: P
    init() { key = EC_KEY_new(415); precondition(EC_KEY_generate_key(key) == 1) }
    init?(secret: [UInt8]) {
        guard secret.count == 32 else { return nil }
        key = EC_KEY_new(415)
        let n = BN_bin2bn(secret, 32, nil), g = EC_KEY_get0_group(key), p = EC_POINT_new(g)
        guard EC_KEY_set_private_key(key, n) == 1, EC_POINT_mul(g, p, n, nil, nil, nil) == 1, EC_KEY_set_public_key(key, p) == 1 else { return nil }
    }
    var secret: [UInt8] { var o = [UInt8](repeating: 0, count: 32); _ = BN_bn2binpad(EC_KEY_get0_private_key(key), &o, 32); return o }
    var pub: [UInt8] { var o = [UInt8](repeating: 0, count: 65); _ = EC_POINT_point2oct(EC_KEY_get0_group(key), EC_KEY_get0_public_key(key), 4, &o, 65, nil); return Array(o[1...]) }
    func agree(_ other: [UInt8]) -> [UInt8]? {
        let g = EC_KEY_get0_group(key), p = EC_POINT_new(g)
        guard other.count == 64, EC_POINT_oct2point(g, p, [4] + other, 65, nil) == 1 else { return nil }
        var o = [UInt8](repeating: 0, count: 32)
        return ECDH_compute_key(&o, 32, p, key, nil) == 32 ? Crypt.sha(o) : nil
    }
}
final class Gcm {
    private let key: [UInt8]
    init(_ k: [UInt8]) { key = k }
    func seal(_ n: UInt64, _ d: [UInt8], head: [UInt8]) -> [UInt8] {
        let c = CTX_new(); defer { CTX_free(c) }
        var o = [UInt8](repeating: 0, count: d.count + 16), l: Int32 = 0, tag = [UInt8](repeating: 0, count: 16)
        _ = CipherInit(c, EVP_aes_256_gcm(), nil, key, number(n), 1)
        _ = CipherUpdate(c, nil, &l, head, Int32(head.count)); _ = CipherUpdate(c, &o, &l, d, Int32(d.count))
        var e = [UInt8](repeating: 0, count: 16); _ = CipherFinal(c, &e, &l); _ = CTX_ctrl(c, 0x10, 16, &tag)
        return Array(o[0..<d.count]) + tag
    }
    func open(_ n: UInt64, _ s: ArraySlice<UInt8>, head: [UInt8]) -> [UInt8]? {
        guard s.count >= 16 else { return nil }
        let d = Array(s.dropLast(16)); var tag = Array(s.suffix(16))
        let c = CTX_new(); defer { CTX_free(c) }
        var o = [UInt8](repeating: 0, count: d.count + 16), l: Int32 = 0
        _ = CipherInit(c, EVP_aes_256_gcm(), nil, key, number(n), 0)
        _ = CipherUpdate(c, nil, &l, head, Int32(head.count)); _ = CipherUpdate(c, &o, &l, d, Int32(d.count))
        _ = CTX_ctrl(c, 0x11, 16, &tag)
        var e = [UInt8](repeating: 0, count: 16)
        return CipherFinal(c, &e, &l) == 1 ? Array(o[0..<d.count]) : nil
    }
}
#endif

/// 12 bytes: four zeros and the number, which is never used twice with a key.
func number(_ n: UInt64) -> [UInt8] { [0, 0, 0, 0] + (0..<8).map { UInt8(truncatingIfNeeded: n >> (56 - 8 * UInt64($0))) } }
