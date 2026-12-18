import Foundation
import Testing
@testable import QuadernoKit

@Suite("BigUInt and Diffie-Hellman Group 14")
struct BigUIntAndDHTests {
    @Test("Basic arithmetic and modular exponentiation")
    func basicArithmeticAndModPow() {
        let a = BigUInt(hexString: "0x123456789ABCDEF0123456789ABCDEF0")!
        let b = BigUInt(hexString: "0xFEDCBA9876543210FEDCBA9876543210")!
        let sum = a + b
        #expect(sum - a == b)
        #expect(sum - b == a)

        // Fermat check: 2^100 mod 1000000007 == 976371285
        let mod = BigUInt(1_000_000_007)
        let res = BigUInt(2).modPow(BigUInt(100), modulus: mod)
        #expect(res == BigUInt(976_371_285))

        // Even modulus fallback: 3^13 = 1,594,323 -> mod 1000 == 323
        let evenRes = BigUInt(3).modPow(BigUInt(13), modulus: BigUInt(1000))
        #expect(evenRes == BigUInt(323))
    }

    @Test("Big-endian byte round-trip with padding and leading zero sign byte")
    func bigEndianByteRoundTrip() {
        let raw = Data([0x00, 0x80, 0x01, 0xFF])
        let value = BigUInt(bigEndianBytes: raw)
        #expect(value.toBigEndianBytes() == Data([0x80, 0x01, 0xFF]))
        #expect(value.toBigEndianBytes(paddedTo: 5) == Data([0x00, 0x00, 0x80, 0x01, 0xFF]))
    }

    @Test("RFC 3526 Group 14 2048-bit DH shared secret agreement")
    func dhGroup14SharedSecretAgreement() throws {
        let alice = try DiffieHellman()
        let bob = try DiffieHellman()

        let aliceWire = alice.generatePublicKeyWireBytes()
        let bobWire = bob.generatePublicKeyWireBytes()
        #expect(aliceWire.count == 257)
        #expect(aliceWire.first == 0x00)
        #expect(bobWire.count == 257)

        let aliceShared = try alice.computeSharedSecret(peerPublicKeyBytes: bobWire)
        let bobShared = try bob.computeSharedSecret(peerPublicKeyBytes: aliceWire)

        #expect(aliceShared.count == 256)
        #expect(aliceShared == bobShared)
    }

    @Test("DH rejects invalid peer public keys")
    func dhRejectsInvalidPeerKey() throws {
        let dh = try DiffieHellman()
        #expect(!dh.isValidPeerPublicKey(BigUInt(0)))
        #expect(!dh.isValidPeerPublicKey(BigUInt(1)))
        #expect(!dh.isValidPeerPublicKey(DiffieHellman.group14Prime - BigUInt(1)))
        #expect(!dh.isValidPeerPublicKey(DiffieHellman.group14Prime))
    }
}
