import Foundation

/// Minimal ASN.1 DER and PEM codec for RSA-2048 keys (PKCS#1, PKCS#8, SPKI) and X.509 certificates.
public enum PEMCodec {
    /// Decodes the base64 payload inside a PEM block (e.g., `-----BEGIN ...-----`).
    public static func decodePEM(_ pem: String) throws -> (label: String, der: Data) {
        let lines = pem
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        guard let beginIndex = lines.firstIndex(where: { $0.hasPrefix("-----BEGIN ") && $0.hasSuffix("-----") }),
              let endIndex = lines[beginIndex...].firstIndex(where: { $0.hasPrefix("-----END ") && $0.hasSuffix("-----") }),
              endIndex > beginIndex else {
            throw QuadernoError.cryptoError("Invalid PEM format: missing BEGIN/END markers")
        }

        let beginLine = lines[beginIndex]
        let label = String(beginLine.dropFirst("-----BEGIN ".count).dropLast("-----".count))
        let base64Body = lines[(beginIndex + 1)..<endIndex].joined()

        guard let der = Data(base64Encoded: base64Body, options: .ignoreUnknownCharacters), !der.isEmpty else {
            throw QuadernoError.cryptoError("Invalid PEM base64 payload")
        }
        return (label, der)
    }

    /// Encodes DER bytes into 64-character wrapped PEM text.
    public static func encodePEM(der: Data, label: String) -> String {
        let base64 = der.base64EncodedString()
        var lines: [String] = ["-----BEGIN \(label)-----"]
        var index = base64.startIndex
        while index < base64.endIndex {
            let next = base64.index(index, offsetBy: 64, limitedBy: base64.endIndex) ?? base64.endIndex
            lines.append(String(base64[index..<next]))
            index = next
        }
        lines.append("-----END \(label)-----")
        return lines.joined(separator: "\n")
    }

    /// Wraps a PKCS#1 `RSAPublicKey` DER blob into an X.509 `SubjectPublicKeyInfo` (SPKI) DER blob.
    /// This matches PyCryptodome's `RSA.publickey().exportKey("PEM")` (`-----BEGIN PUBLIC KEY-----`).
    public static func wrapRSAPublicKeyToSPKI(pkcs1PublicKeyDER: Data) -> Data {
        // AlgorithmIdentifier for rsaEncryption (OID 1.2.840.113549.1.1.1) + NULL parameters
        let rsaAlgorithmIdentifier = Data([
            0x30, 0x0D,
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00,
        ])
        // BIT STRING with 0 unused bits
        var bitStringPayload = Data([0x00])
        bitStringPayload.append(pkcs1PublicKeyDER)
        let bitString = asn1TLV(tag: 0x03, value: bitStringPayload)

        var sequencePayload = rsaAlgorithmIdentifier
        sequencePayload.append(bitString)
        return asn1TLV(tag: 0x30, value: sequencePayload)
    }

    /// Extracts PKCS#1 `RSAPrivateKey` DER from either a PKCS#1 (`RSA PRIVATE KEY`)
    /// or PKCS#8 (`PRIVATE KEY`) PEM string so `SecKeyCreateWithData` can import both.
    public static func extractPKCS1PrivateKeyDER(fromPEM pem: String) throws -> Data {
        let (label, der) = try decodePEM(pem)
        if label == "RSA PRIVATE KEY" {
            return der
        }
        if label == "PRIVATE KEY" {
            return try unwrapPKCS8RSAPrivateKey(pkcs8DER: der)
        }
        throw QuadernoError.cryptoError("Unsupported private key PEM label: \(label)")
    }

    /// Unwraps PKCS#8 `PrivateKeyInfo` -> inner PKCS#1 `RSAPrivateKey` OCTET STRING.
    public static func unwrapPKCS8RSAPrivateKey(pkcs8DER: Data) throws -> Data {
        let bytes = Array(pkcs8DER)
        var offset = 0
        // Outer SEQUENCE
        let (seqTag, seqEnd) = try readASN1Header(bytes: bytes, offset: &offset)
        guard seqTag == 0x30, seqEnd <= bytes.count else {
            throw QuadernoError.cryptoError("Invalid PKCS#8 structure")
        }
        // version INTEGER
        let (verTag, verEnd) = try readASN1Header(bytes: bytes, offset: &offset)
        guard verTag == 0x02 else {
            throw QuadernoError.cryptoError("Invalid PKCS#8 version field")
        }
        offset = verEnd
        // privateKeyAlgorithm SEQUENCE
        let (algTag, algEnd) = try readASN1Header(bytes: bytes, offset: &offset)
        guard algTag == 0x30 else {
            throw QuadernoError.cryptoError("Invalid PKCS#8 algorithm identifier")
        }
        offset = algEnd
        // privateKey OCTET STRING
        let (keyTag, keyEnd) = try readASN1Header(bytes: bytes, offset: &offset)
        guard keyTag == 0x04, keyEnd <= seqEnd else {
            throw QuadernoError.cryptoError("Invalid PKCS#8 private key octet string")
        }
        return Data(bytes[offset..<keyEnd])
    }

    private static func asn1TLV(tag: UInt8, value: Data) -> Data {
        var out = Data([tag])
        let len = value.count
        if len < 0x80 {
            out.append(UInt8(len))
        } else if len <= 0xFF {
            out.append(0x81)
            out.append(UInt8(len))
        } else if len <= 0xFFFF {
            out.append(0x82)
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        } else {
            out.append(0x83)
            out.append(UInt8((len >> 16) & 0xFF))
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        }
        out.append(value)
        return out
    }

    private static func readASN1Header(bytes: [UInt8], offset: inout Int) throws -> (tag: UInt8, contentEnd: Int) {
        guard offset + 2 <= bytes.count else {
            throw QuadernoError.cryptoError("Truncated ASN.1 DER data")
        }
        let tag = bytes[offset]
        offset += 1
        let lenByte = bytes[offset]
        offset += 1

        let length: Int
        if (lenByte & 0x80) == 0 {
            length = Int(lenByte)
        } else {
            let count = Int(lenByte & 0x7F)
            guard count > 0 && count <= 4 && offset + count <= bytes.count else {
                throw QuadernoError.cryptoError("Invalid ASN.1 DER length")
            }
            var l = 0
            for _ in 0..<count {
                l = (l << 8) | Int(bytes[offset])
                offset += 1
            }
            length = l
        }
        let end = offset + length
        guard end <= bytes.count else {
            throw QuadernoError.cryptoError("ASN.1 DER element exceeds buffer bounds")
        }
        return (tag, end)
    }
}
