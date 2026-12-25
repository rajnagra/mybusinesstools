import CryptoKit
import Foundation

/// End-to-end encryption between the host and one guest, on top of MultipeerConnectivity's own
/// encryption, plus a 6-digit safety code the two people can compare to know nobody is in the middle.
///
/// The handshake is a short-authentication-string exchange (the idea behind ZRTP):
/// 1. Host → guest: a hash that commits to the host's new public key (`commit`).
/// 2. Guest → host: the guest's public key.
/// 3. Host → guest: the host's public key, which must match the commitment.
/// Because the host commits before seeing the guest's key, and the guest sends its key before
/// seeing the host's, someone in the middle can't search for keys that make both safety codes
/// match. The host makes a fresh key for every guest, so joining a room first doesn't help either.
struct SecureChannel {
    let safetyCode: String
    private let key: SymmetricKey

    /// - Parameters:
    ///   - mine: this phone's private key for this connection.
    ///   - hostKey/guestKey: both public keys (raw bytes), in that order on both phones.
    init?(mine: Curve25519.KeyAgreement.PrivateKey, hostKey: Data, guestKey: Data) {
        let theirs = mine.publicKey.rawRepresentation == hostKey ? guestKey : hostKey
        guard let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let secret = try? mine.sharedSecretFromKeyAgreement(with: publicKey) else { return nil }
        key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: hostKey + guestKey,
                                             sharedInfo: Data("mbt-chat-v1".utf8), outputByteCount: 32)
        safetyCode = Self.code(hostKey: hostKey, guestKey: guestKey)
    }

    static func code(hostKey: Data, guestKey: Data) -> String {
        let digest = SHA256.hash(data: Data("mbt-safety".utf8) + hostKey + guestKey)
        let number = digest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
        return String(format: "%03d %03d", number / 1000, number % 1000)
    }

    static func commitment(to publicKey: Data) -> Data {
        Data(SHA256.hash(data: Data("mbt-commit".utf8) + publicKey))
    }

    func seal(_ data: Data) -> Data? {
        try? ChaChaPoly.seal(data, using: key).combined
    }

    func open(_ data: Data) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: data) else { return nil }
        return try? ChaChaPoly.open(box, using: key)
    }
}

/// What actually travels between phones. Only the handshake is unsealed.
enum ChatEnvelope: Codable {
    case commit(Data)
    case guestKey(Data)
    case hostKey(Data)
    case sealed(Data)
}
