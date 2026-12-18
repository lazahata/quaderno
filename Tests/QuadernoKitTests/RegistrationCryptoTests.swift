import Foundation
import Security
import Testing
@testable import QuadernoKit

@Suite("Registration and Authentication Crypto")
struct RegistrationCryptoTests {
    @Test("PBKDF2-HMAC-SHA256 matches RFC 6070 / standard test vector")
    func pbkdf2TestVector() throws {
        // PBKDF2-HMAC-SHA256("password", "salt", 1, 48 bytes)
        let keys = try RegistrationCrypto.deriveKeys(
            sharedSecret: Data("password".utf8),
            salt: Data("salt".utf8),
            iterations: 1
        )
        let combined = (keys.authKey + keys.keyWrapKey).map { String(format: "%02x", $0) }.joined()
        // First 32 bytes from known RFC/Python hashlib.pbkdf2_hmac('sha256', b'password', b'salt', 1, 48)
        #expect(combined.hasPrefix("120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"))
        #expect(keys.authKey.count == 32)
        #expect(keys.keyWrapKey.count == 16)
    }

    @Test("AES-128-CBC + KWA wrap and unwrap round-trip & tamper detection")
    func wrapUnwrapRoundTrip() throws {
        let authKey = try RegistrationCrypto.randomBytes(count: 32)
        let keyWrapKey = try RegistrationCrypto.randomBytes(count: 16)
        let payload = Data("device-uuid-and-public-key-payload".utf8)

        let wrapped = try RegistrationCrypto.wrap(data: payload, authKey: authKey, keyWrapKey: keyWrapKey)
        let unwrapped = try RegistrationCrypto.unwrap(wrapped: wrapped, authKey: authKey, keyWrapKey: keyWrapKey)
        #expect(unwrapped == payload)

        // Tampering with authKey or ciphertext must fail verification
        let wrongAuthKey = try RegistrationCrypto.randomBytes(count: 32)
        #expect(throws: QuadernoError.self) {
            _ = try RegistrationCrypto.unwrap(wrapped: wrapped, authKey: wrongAuthKey, keyWrapKey: keyWrapKey)
        }

        var tampered = wrapped
        tampered[0] ^= 0xFF
        #expect(throws: QuadernoError.self) {
            _ = try RegistrationCrypto.unwrap(wrapped: tampered, authKey: authKey, keyWrapKey: keyWrapKey)
        }
    }

    @Test("RSA-2048 generation, PEM SPKI export, and PKCS#1 v1.5 SHA-256 nonce signing")
    func rsaKeyGenAndNonceSignature() throws {
        let keyPair = try RegistrationCrypto.generateRSA2048KeyPair()
        #expect(keyPair.privateKeyPEM.hasPrefix("-----BEGIN RSA PRIVATE KEY-----"))
        #expect(keyPair.publicKeyPEM.hasPrefix("-----BEGIN PUBLIC KEY-----"))

        let nonce = "1234567890abcdef"
        let sigBase64 = try RegistrationCrypto.signNonce(nonce, privateKeyPEM: keyPair.privateKeyPEM)
        let sigData = try #require(Data(base64Encoded: sigBase64))
        #expect(sigData.count == 256) // 2048-bit RSA signature

        // Verify signature using the imported private key's derived public key
        let secPriv = try RegistrationCrypto.importRSAPrivateKey(pem: keyPair.privateKeyPEM)
        let secPub = try #require(SecKeyCopyPublicKey(secPriv))
        var verifyError: Unmanaged<CFError>?
        let valid = SecKeyVerifySignature(
            secPub,
            .rsaSignatureMessagePKCS1v15SHA256,
            Data(nonce.utf8) as CFData,
            sigData as CFData,
            &verifyError
        )
        #expect(valid)
    }
}
