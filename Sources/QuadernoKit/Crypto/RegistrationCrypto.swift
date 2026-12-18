import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Cryptographic primitives for Quaderno A4 Gen 1 pairing and session authentication.
public enum RegistrationCrypto {
    public struct DerivedKeys: Sendable, Equatable {
        public let authKey: Data      // 32 bytes
        public let keyWrapKey: Data   // 16 bytes
    }

    public struct RSAKeyPairPEM: Sendable, Equatable {
        public let privateKeyPEM: String // -----BEGIN RSA PRIVATE KEY----- (PKCS#1)
        public let publicKeyPEM: String  // -----BEGIN PUBLIC KEY----- (SPKI)
    }

    /// Generates cryptographically secure random bytes.
    public static func randomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { ptr in
            SecRandomCopyBytes(kSecRandomDefault, count, ptr.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw QuadernoError.cryptoError("SecRandomCopyBytes failed with status \(status)")
        }
        return data
    }

    /// Computes HMAC-SHA256(key, message).
    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
    }

    /// Derives the 32-byte `authKey` and 16-byte `keyWrapKey` using PBKDF2-HMAC-SHA256 (10,000 iterations).
    public static func deriveKeys(
        sharedSecret: Data,
        salt: Data,
        iterations: UInt32 = 10_000
    ) throws -> DerivedKeys {
        let totalLength = 48
        var derived = Data(count: totalLength)

        let status: CCCryptorStatus = derived.withUnsafeMutableBytes { derivedPtr in
            sharedSecret.withUnsafeBytes { secretPtr in
                salt.withUnsafeBytes { saltPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        secretPtr.bindMemory(to: Int8.self).baseAddress,
                        sharedSecret.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                        totalLength
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw QuadernoError.cryptoError("PBKDF2 key derivation failed (status \(status))")
        }

        return DerivedKeys(
            authKey: Data(derived.prefix(32)),
            keyWrapKey: Data(derived.suffix(16))
        )
    }

    /// Quaderno registration `wrap`: appends 8-byte truncated HMAC-SHA256 (KWA),
    /// encrypts with AES-128-CBC + PKCS#7 padding, and appends the 16-byte IV.
    public static func wrap(
        data: Data,
        authKey: Data,
        keyWrapKey: Data,
        iv explicitIV: Data? = nil
    ) throws -> Data {
        let kwa = hmacSHA256(key: authKey, message: data).prefix(8)
        let plaintext = data + kwa
        let iv: Data
        if let explicitIV {
            guard explicitIV.count == kCCBlockSizeAES128 else {
                throw QuadernoError.cryptoError("AES-CBC IV must be 16 bytes")
            }
            iv = explicitIV
        } else {
            iv = try randomBytes(count: kCCBlockSizeAES128)
        }

        let ciphertext = try aesCBCCrypt(
            operation: CCOperation(kCCEncrypt),
            input: plaintext,
            key: keyWrapKey,
            iv: iv
        )
        return ciphertext + iv
    }

    /// Quaderno registration `unwrap`: splits trailing 16-byte IV, decrypts AES-128-CBC + PKCS#7,
    /// verifies trailing 8-byte KWA, and returns the original payload.
    public static func unwrap(
        wrapped: Data,
        authKey: Data,
        keyWrapKey: Data
    ) throws -> Data {
        guard wrapped.count >= kCCBlockSizeAES128 * 2 else {
            throw QuadernoError.cryptoError("Wrapped payload is too short")
        }
        let iv = Data(wrapped.suffix(kCCBlockSizeAES128))
        let ciphertext = Data(wrapped.dropLast(kCCBlockSizeAES128))

        let decrypted = try aesCBCCrypt(
            operation: CCOperation(kCCDecrypt),
            input: ciphertext,
            key: keyWrapKey,
            iv: iv
        )
        guard decrypted.count >= 8 else {
            throw QuadernoError.cryptoError("Decrypted payload is too short to contain KWA")
        }

        let payload = Data(decrypted.dropLast(8))
        let kwa = Data(decrypted.suffix(8))
        let expectedKWA = Data(hmacSHA256(key: authKey, message: payload).prefix(8))

        guard constantTimeEqual(kwa, expectedKWA) else {
            throw QuadernoError.cryptoError("Unwrapped KWA verification failed (wrong PIN or corrupted response)")
        }
        return payload
    }

    /// Generates an ephemeral 2048-bit RSA key pair exported as PEM strings.
    public static func generateRSA2048KeyPair() throws -> RSAKeyPairPEM {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
        ]
        var cfError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &cfError) else {
            let msg = cfError?.takeRetainedValue().localizedDescription ?? "Unknown Security error"
            throw QuadernoError.cryptoError("Failed to generate RSA-2048 key: \(msg)")
        }
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw QuadernoError.cryptoError("Failed to derive RSA public key")
        }

        guard let privateDER = SecKeyCopyExternalRepresentation(privateKey, &cfError) as Data? else {
            let msg = cfError?.takeRetainedValue().localizedDescription ?? "Unknown Security error"
            throw QuadernoError.cryptoError("Failed to export RSA private key: \(msg)")
        }
        guard let publicPKCS1DER = SecKeyCopyExternalRepresentation(publicKey, &cfError) as Data? else {
            let msg = cfError?.takeRetainedValue().localizedDescription ?? "Unknown Security error"
            throw QuadernoError.cryptoError("Failed to export RSA public key: \(msg)")
        }

        let spkiDER = PEMCodec.wrapRSAPublicKeyToSPKI(pkcs1PublicKeyDER: publicPKCS1DER)
        return RSAKeyPairPEM(
            privateKeyPEM: PEMCodec.encodePEM(der: privateDER, label: "RSA PRIVATE KEY"),
            publicKeyPEM: PEMCodec.encodePEM(der: spkiDER, label: "PUBLIC KEY")
        )
    }

    /// Imports an RSA private key from PKCS#1 or PKCS#8 PEM into a `SecKey`.
    public static func importRSAPrivateKey(pem: String) throws -> SecKey {
        let pkcs1DER = try PEMCodec.extractPKCS1PrivateKeyDER(fromPEM: pem)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ]
        var cfError: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1DER as CFData, attributes as CFDictionary, &cfError) else {
            let msg = cfError?.takeRetainedValue().localizedDescription ?? "Unknown Security error"
            throw QuadernoError.cryptoError("Failed to import RSA private key: \(msg)")
        }
        return key
    }

    /// Signs a challenge nonce using RSASSA-PKCS1-v1_5 with SHA-256 and returns Base64-encoded signature.
    public static func signNonce(_ nonce: String, privateKeyPEM: String) throws -> String {
        let secKey = try importRSAPrivateKey(pem: privateKeyPEM)
        let data = Data(nonce.utf8)
        var cfError: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            data as CFData,
            &cfError
        ) as Data? else {
            let msg = cfError?.takeRetainedValue().localizedDescription ?? "Unknown Security error"
            throw QuadernoError.cryptoError("Failed to sign auth nonce: \(msg)")
        }
        return signature.base64EncodedString()
    }

    /// Constant-time comparison for MAC verification.
    public static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) {
            diff |= x ^ y
        }
        return diff == 0
    }

    private static func aesCBCCrypt(
        operation: CCOperation,
        input: Data,
        key: Data,
        iv: Data
    ) throws -> Data {
        guard key.count == kCCKeySizeAES128 else {
            throw QuadernoError.cryptoError("AES-128 key must be 16 bytes (got \(key.count))")
        }
        let bufferCapacity = input.count + kCCBlockSizeAES128
        var output = Data(count: bufferCapacity)
        var numBytesProcessed: size_t = 0

        let status: CCCryptorStatus = output.withUnsafeMutableBytes { outPtr in
            input.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress,
                            key.count,
                            ivPtr.baseAddress,
                            inPtr.baseAddress,
                            input.count,
                            outPtr.baseAddress,
                            bufferCapacity,
                            &numBytesProcessed
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else {
            throw QuadernoError.cryptoError("AES-128-CBC operation failed (status \(status))")
        }
        output.count = numBytesProcessed
        return output
    }
}
