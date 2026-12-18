import Foundation
import Security

/// RFC 3526 Group 14 (2048-bit MODP) Diffie-Hellman used during Quaderno Gen 1 pairing.
public struct DiffieHellman: Sendable {
    /// RFC 3526 2048-bit MODP prime (Group 14).
    public static let group14PrimeHex =
        "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1" +
        "29024E088A67CC74020BBEA63B139B22514A08798E3404DD" +
        "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245" +
        "E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED" +
        "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D" +
        "C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F" +
        "83655D23DCA3AD961C62F356208552BB9ED529077096966D" +
        "670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B" +
        "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9" +
        "DE2BCBF6955817183995497CEA956AE515D2261898FA0510" +
        "15728E5A8AACAA68FFFFFFFFFFFFFFFF"

    public static let group14Prime: BigUInt = BigUInt(hexString: group14PrimeHex)!
    public static let group14Generator: BigUInt = BigUInt(2)
    public static let group14SafePrimeSubgroupOrder: BigUInt = (group14Prime - .one).shiftedRight(by: 1)

    public let prime: BigUInt
    public let generator: BigUInt
    public let privateKey: BigUInt

    public init(privateKey: BigUInt? = nil) throws {
        self.prime = Self.group14Prime
        self.generator = Self.group14Generator
        if let key = privateKey {
            self.privateKey = key
        } else {
            var bytes = Data(count: 32)
            let status = bytes.withUnsafeMutableBytes { ptr in
                SecRandomCopyBytes(kSecRandomDefault, 32, ptr.baseAddress!)
            }
            guard status == errSecSuccess else {
                throw QuadernoError.cryptoError("Failed to generate random bytes for DH private key (OSStatus \(status))")
            }
            self.privateKey = BigUInt(bigEndianBytes: bytes)
        }
    }

    /// Computes `A = g^a mod p`.
    public func generatePublicKey() -> BigUInt {
        generator.modPow(privateKey, modulus: prime)
    }

    /// Encodes our public key with the leading 0x00 sign byte (257 bytes) expected by the device.
    public func generatePublicKeyWireBytes() -> Data {
        Data([0x00]) + generatePublicKey().toBigEndianBytes(paddedTo: 256)
    }

    /// Validates peer public key per NIST SP 800-56A for safe primes:
    /// `2 <= yb <= p - 2` and `yb^((p - 1) / 2) mod p == 1`.
    public func isValidPeerPublicKey(_ peerPublicKey: BigUInt) -> Bool {
        let two = BigUInt(2)
        let maxAllowed = prime - two
        guard peerPublicKey >= two && peerPublicKey <= maxAllowed else {
            return false
        }
        return peerPublicKey.modPow(Self.group14SafePrimeSubgroupOrder, modulus: prime) == .one
    }

    /// Computes shared secret `zz = yb^a mod p`, zero-padded to 256 bytes big-endian.
    public func computeSharedSecret(peerPublicKeyBytes: Data) throws -> Data {
        let yb = BigUInt(bigEndianBytes: peerPublicKeyBytes)
        guard isValidPeerPublicKey(yb) else {
            throw QuadernoError.cryptoError("Invalid Diffie-Hellman public key received from device")
        }
        let shared = yb.modPow(privateKey, modulus: prime)
        return shared.toBigEndianBytes(paddedTo: 256)
    }
}
