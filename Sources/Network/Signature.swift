import Foundation
import CryptoKit

/// 网关签名，逆向自 smali/m3/a.smali 与 smali/R3/a.smali
enum Signer {
    static let salt = "PmBabqXi8dUgYOh7cR1TGCpWiLvcKMQKbs4kEMhbqUWInsv1uh4W+PkNQTVs1P4yhCJubzUw2OG5TjvjyMQIDAQAB"

    private static let charset = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

    static func nonce(length: Int = 16) -> String {
        var rng = SystemRandomNumberGenerator()
        var out = String()
        out.reserveCapacity(length)
        for _ in 0..<length {
            out.append(charset[Int.random(in: 0..<charset.count, using: &rng)])
        }
        return out
    }

    static func signTime(_ date: Date = Date()) -> String {
        String(Int64(date.timeIntervalSince1970 * 1000))
    }

    static func signature(signTime: String, nonce: String) -> String {
        let text = signTime + nonce + salt
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
