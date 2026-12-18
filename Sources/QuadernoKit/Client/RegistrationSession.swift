import Foundation

/// Implements the 6-step cryptographic PIN pairing handshake with a Quaderno A4 Gen 1
/// over HTTP port 8080 (`dpt-rp1-py` compatible).
public struct RegistrationSession: Sendable {
    /// Intermediate state held between requesting the PIN (displayed on the Quaderno screen)
    /// and submitting the user-entered PIN to finish registration.
    public struct PendingPINState: Sendable {
        public let address: String
        public let port: Int
        public let serialNumber: String?
        public let modelName: String?
        let n1: Data
        let n2: Data
        let yb: Data      // Exact raw bytes from device (may be 257 bytes with 0x00 sign byte)
        let ya: Data
        let eHash: Data
        let m3hmac: Data
        let authKey: Data
        let keyWrapKey: Data
    }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Steps 1–3: cleans up stale state, triggers the PIN prompt on the Quaderno screen,
    /// performs DH-2048 key exchange, and verifies M3.
    public func startPairing(address: String, port: Int = 8080) async throws -> PendingPINState {
        // Best-effort probe of serial/model for labeling the saved device
        let deviceInfo = try? await BonjourDiscovery.probeRegistrationInfo(
            host: address,
            port: port,
            session: session
        )

        // Step 1: Cleanup any stale registration state
        _ = try? await sendRegistrationRequest(
            method: "PUT",
            host: address,
            port: port,
            path: "/register/cleanup",
            body: nil
        )

        // Step 2: Request PIN (M1)
        let m1Data = try await sendRegistrationRequest(
            method: "POST",
            host: address,
            port: port,
            path: "/register/pin",
            body: nil
        )
        let m1 = try decodeJSONDict(m1Data)
        guard let n1B64 = m1["a"], let macB64 = m1["b"], let ybB64 = m1["c"],
              let n1 = Data(base64Encoded: n1B64),
              let mac = Data(base64Encoded: macB64),
              let yb = Data(base64Encoded: ybB64) else {
            throw QuadernoError.registrationFailed("Invalid M1 response from /register/pin")
        }

        // Compute DH-2048 keys & shared secret
        let n2 = try RegistrationCrypto.randomBytes(count: 16)
        let dh = try DiffieHellman()
        let ya = dh.generatePublicKeyWireBytes()
        let zz = try dh.computeSharedSecret(peerPublicKeyBytes: yb)

        let derived = try RegistrationCrypto.deriveKeys(sharedSecret: zz, salt: n1 + mac + n2)

        // Step 3: Hash exchange (M2 -> M3)
        // IMPORTANT: Use exact raw `yb` bytes from M1 to match the device's Java BigInteger.toByteArray() HMAC input.
        let m2hmac = RegistrationCrypto.hmacSHA256(
            key: derived.authKey,
            message: n1 + mac + yb + n1 + n2 + mac + ya
        )
        let m2: [String: String] = [
            "a": n1.base64EncodedString(),
            "b": n2.base64EncodedString(),
            "c": mac.base64EncodedString(),
            "d": ya.base64EncodedString(),
            "e": m2hmac.base64EncodedString(),
        ]

        let m3Data = try await sendRegistrationRequest(
            method: "POST",
            host: address,
            port: port,
            path: "/register/hash",
            body: m2
        )
        let m3 = try decodeJSONDict(m3Data)
        guard let m3NonceB64 = m3["a"], let eHashB64 = m3["b"], let m3HmacB64 = m3["e"],
              let m3Nonce = Data(base64Encoded: m3NonceB64),
              let eHash = Data(base64Encoded: eHashB64),
              let m3hmac = Data(base64Encoded: m3HmacB64) else {
            throw QuadernoError.registrationFailed("Invalid M3 response from /register/hash")
        }

        guard RegistrationCrypto.constantTimeEqual(m3Nonce, n2) else {
            throw QuadernoError.registrationFailed("M3 nonce mismatch")
        }
        let expectedM3HMAC = RegistrationCrypto.hmacSHA256(
            key: derived.authKey,
            message: n1 + n2 + mac + ya + m2hmac + n2 + eHash
        )
        guard RegistrationCrypto.constantTimeEqual(m3hmac, expectedM3HMAC) else {
            throw QuadernoError.registrationFailed("M3 HMAC verification failed")
        }

        return PendingPINState(
            address: address,
            port: port,
            serialNumber: deviceInfo?.serialNumber,
            modelName: deviceInfo?.modelName,
            n1: n1,
            n2: n2,
            yb: yb,
            ya: ya,
            eHash: eHash,
            m3hmac: m3hmac,
            authKey: derived.authKey,
            keyWrapKey: derived.keyWrapKey
        )
    }

    /// Steps 4–6: proves knowledge of the PIN, receives the device CA cert,
    /// generates RSA-2048 credentials, registers them on the Quaderno, and cleans up.
    public func completePairing(
        pin: String,
        state: PendingPINState,
        displayName: String? = nil
    ) async throws -> QuadernoCredentials {
        let trimmedPIN = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPIN.isEmpty else {
            throw QuadernoError.registrationFailed("PIN cannot be empty")
        }

        // Step 4: Prove PIN & fetch device CA certificate (M4 -> M5)
        let psk = RegistrationCrypto.hmacSHA256(key: state.authKey, message: Data(trimmedPIN.utf8))
        let rs = try RegistrationCrypto.randomBytes(count: 16)
        let rHash = RegistrationCrypto.hmacSHA256(
            key: state.authKey,
            message: rs + psk + state.yb + state.ya
        )
        let wrappedRs = try RegistrationCrypto.wrap(
            data: rs,
            authKey: state.authKey,
            keyWrapKey: state.keyWrapKey
        )
        let m4hmac = RegistrationCrypto.hmacSHA256(
            key: state.authKey,
            message: state.n2 + state.eHash + state.m3hmac + state.n1 + rHash + wrappedRs
        )
        let m4: [String: String] = [
            "a": state.n1.base64EncodedString(),
            "b": rHash.base64EncodedString(),
            "d": wrappedRs.base64EncodedString(),
            "e": m4hmac.base64EncodedString(),
        ]

        let m5Data = try await sendRegistrationRequest(
            method: "POST",
            host: state.address,
            port: state.port,
            path: "/register/ca",
            body: m4
        )
        let m5 = try decodeJSONDict(m5Data)
        guard let m5NonceB64 = m5["a"], let wrappedEsCertB64 = m5["d"], let m5HmacB64 = m5["e"],
              let m5Nonce = Data(base64Encoded: m5NonceB64),
              let wrappedEsCert = Data(base64Encoded: wrappedEsCertB64),
              let m5hmac = Data(base64Encoded: m5HmacB64) else {
            throw QuadernoError.registrationFailed("Invalid M5 response from /register/ca (check PIN)")
        }

        guard RegistrationCrypto.constantTimeEqual(m5Nonce, state.n2) else {
            throw QuadernoError.registrationFailed("M5 nonce mismatch")
        }
        let expectedM5HMAC = RegistrationCrypto.hmacSHA256(
            key: state.authKey,
            message: state.n1 + rHash + wrappedRs + m4hmac + state.n2 + wrappedEsCert
        )
        guard RegistrationCrypto.constantTimeEqual(m5hmac, expectedM5HMAC) else {
            throw QuadernoError.registrationFailed("M5 HMAC verification failed (incorrect PIN)")
        }

        let esCert = try RegistrationCrypto.unwrap(
            wrapped: wrappedEsCert,
            authKey: state.authKey,
            keyWrapKey: state.keyWrapKey
        )
        guard esCert.count > 16 else {
            throw QuadernoError.registrationFailed("Invalid certificate payload from device")
        }
        let es = Data(esCert.prefix(16))
        let certData = Data(esCert.dropFirst(16))

        let expectedEHash = RegistrationCrypto.hmacSHA256(
            key: state.authKey,
            message: es + psk + state.yb + state.ya
        )
        guard RegistrationCrypto.constantTimeEqual(expectedEHash, state.eHash) else {
            throw QuadernoError.registrationFailed("PIN verification failed (eHash mismatch)")
        }

        guard let caCertPEM = String(data: certData, encoding: .utf8) else {
            throw QuadernoError.registrationFailed("Device CA certificate is not valid UTF-8 PEM")
        }

        // Step 5: Generate RSA-2048 keypair + UUID client_id and register (M6)
        let keyPair = try RegistrationCrypto.generateRSA2048KeyPair()
        let clientID = UUID().uuidString.lowercased()
        let payload = Data(clientID.utf8) + Data(keyPair.publicKeyPEM.utf8)
        let wrappedDIDKey = try RegistrationCrypto.wrap(
            data: payload,
            authKey: state.authKey,
            keyWrapKey: state.keyWrapKey
        )
        let m6hmac = RegistrationCrypto.hmacSHA256(
            key: state.authKey,
            message: state.n2 + wrappedEsCert + m5hmac + state.n1 + wrappedDIDKey
        )
        let m6: [String: String] = [
            "a": state.n1.base64EncodedString(),
            "d": wrappedDIDKey.base64EncodedString(),
            "e": m6hmac.base64EncodedString(),
        ]

        _ = try await sendRegistrationRequest(
            method: "POST",
            host: state.address,
            port: state.port,
            path: "/register",
            body: m6
        )

        // Step 6: Finalize cleanup
        _ = try? await sendRegistrationRequest(
            method: "PUT",
            host: state.address,
            port: state.port,
            path: "/register/cleanup",
            body: nil
        )

        let resolvedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? displayName!
            : (state.modelName ?? "Quaderno A4")

        return QuadernoCredentials(
            displayName: resolvedName,
            lastKnownAddress: state.address,
            serialNumber: state.serialNumber,
            modelName: state.modelName,
            clientID: clientID,
            privateKeyPEM: keyPair.privateKeyPEM,
            caCertificatePEM: caCertPEM
        )
    }

    /// Cancels an active pairing attempt and dismisses the PIN screen on the Quaderno.
    public func cancelPairing(address: String, port: Int = 8080) async {
        _ = try? await sendRegistrationRequest(
            method: "PUT",
            host: address,
            port: port,
            path: "/register/cleanup",
            body: nil
        )
    }

    private func sendRegistrationRequest(
        method: String,
        host: String,
        port: Int,
        path: String,
        body: [String: String]?
    ) async throws -> Data {
        let url = try QuadernoURLBuilder.registrationURL(host: host, port: port, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw QuadernoError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw QuadernoError.networkError("Invalid HTTP response during registration")
        }
        guard (200..<300).contains(http.statusCode) else {
            let serverMsg = Self.extractErrorMessage(from: data)
            throw QuadernoError.registrationFailed(
                serverMsg.isEmpty ? "HTTP \(http.statusCode) at \(path)" : "HTTP \(http.statusCode): \(serverMsg)"
            )
        }
        return data
    }

    private func decodeJSONDict(_ data: Data) throws -> [String: String] {
        do {
            return try JSONDecoder().decode([String: String].self, from: data)
        } catch {
            throw QuadernoError.decodingError("Expected JSON map during registration: \(error.localizedDescription)")
        }
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONDecoder().decode([String: String].self, from: data),
           let msg = json["message"] ?? json["error_description"] ?? json["error"] {
            return msg
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
