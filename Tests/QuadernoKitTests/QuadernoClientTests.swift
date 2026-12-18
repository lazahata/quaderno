import Foundation
import Testing
@testable import QuadernoKit

/// Thread-safe URLProtocol stub for testing `RegistrationSession` and `QuadernoClient`.
private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var handlers: [String: @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)] = [:]

    static func register(
        host: String,
        handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    ) {
        lock.lock()
        handlers[host] = handler
        lock.unlock()
    }

    static func unregister(host: String) {
        lock.lock()
        handlers.removeValue(forKey: host)
        lock.unlock()
    }

    static func makeConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }

        // URLSession.uploadTask puts body in httpBodyStream; materialize it into httpBody for assertions.
        var reqCopy = request
        if reqCopy.httpBody == nil, let stream = reqCopy.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 16_384)
            while stream.hasBytesAvailable {
                let read = stream.read(&buf, maxLength: buf.count)
                if read > 0 {
                    data.append(buf, count: read)
                } else {
                    break
                }
            }
            reqCopy.httpBody = data
        }

        do {
            let (response, data) = try handler(reqCopy)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func httpResponse(
    url: URL,
    statusCode: Int = 200,
    headers: [String: String] = ["Content-Type": "application/json"]
) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers)!
}

@Suite("RegistrationSession and QuadernoClient Integration")
struct QuadernoClientTests {
    @Test("Full 6-step PIN registration handshake succeeds with simulated Quaderno device")
    func fullRegistrationHandshake() async throws {
        let host = "reg-test-\(UUID().uuidString.prefix(8)).local"
        defer { MockURLProtocol.unregister(host: host) }

        let expectedPIN = "482910"
        let deviceDH = try DiffieHellman()
        let deviceN1 = try RegistrationCrypto.randomBytes(count: 16)
        let deviceMAC = Data([0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
        // Simulate Java BigInteger.toByteArray() 257-byte signed yb with leading 0x00!
        let deviceYB = deviceDH.generatePublicKeyWireBytes()
        let deviceES = try RegistrationCrypto.randomBytes(count: 16)
        let fakeCACertPEM = "-----BEGIN CERTIFICATE-----\nTUlJQkVURVNU\n-----END CERTIFICATE-----"

        final class DeviceSimState: @unchecked Sendable {
            let lock = NSLock()
            var authKey = Data()
            var keyWrapKey = Data()
            var ya = Data()
            var n2 = Data()
            var eHash = Data()
            var m3hmac = Data()
            var wrappedEsCert = Data()
            var m5hmac = Data()
            var registeredClientID: String?
            var registeredPublicKeyPEM: String?
        }
        let sim = DeviceSimState()

        MockURLProtocol.register(host: host) { request in
            let url = request.url!
            let path = url.path

            switch (request.httpMethod ?? "GET", path) {
            case ("GET", "/register/information"):
                let body = #"{"serial_number":"Q10012345","model_name":"QUADERNO A4"}"#
                return (httpResponse(url: url), Data(body.utf8))

            case ("PUT", "/register/cleanup"):
                return (httpResponse(url: url, statusCode: 204), Data())

            case ("POST", "/register/pin"):
                let payload = [
                    "a": deviceN1.base64EncodedString(),
                    "b": deviceMAC.base64EncodedString(),
                    "c": deviceYB.base64EncodedString(),
                ]
                return (httpResponse(url: url), try JSONEncoder().encode(payload))

            case ("POST", "/register/hash"):
                let m2 = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
                let n1 = Data(base64Encoded: m2["a"]!)!
                let n2 = Data(base64Encoded: m2["b"]!)!
                let mac = Data(base64Encoded: m2["c"]!)!
                let ya = Data(base64Encoded: m2["d"]!)!
                let m2hmac = Data(base64Encoded: m2["e"]!)!

                let zz = try deviceDH.computeSharedSecret(peerPublicKeyBytes: ya)
                let derived = try RegistrationCrypto.deriveKeys(sharedSecret: zz, salt: n1 + mac + n2)

                let expectedM2 = RegistrationCrypto.hmacSHA256(
                    key: derived.authKey,
                    message: n1 + mac + deviceYB + n1 + n2 + mac + ya
                )
                guard expectedM2 == m2hmac else {
                    return (httpResponse(url: url, statusCode: 403), Data(#"{"message":"Bad M2 HMAC"}"#.utf8))
                }

                let psk = RegistrationCrypto.hmacSHA256(key: derived.authKey, message: Data(expectedPIN.utf8))
                let eHash = RegistrationCrypto.hmacSHA256(key: derived.authKey, message: deviceES + psk + deviceYB + ya)
                let m3hmac = RegistrationCrypto.hmacSHA256(
                    key: derived.authKey,
                    message: n1 + n2 + mac + ya + m2hmac + n2 + eHash
                )

                sim.lock.lock()
                sim.authKey = derived.authKey
                sim.keyWrapKey = derived.keyWrapKey
                sim.ya = ya
                sim.n2 = n2
                sim.eHash = eHash
                sim.m3hmac = m3hmac
                sim.lock.unlock()

                let m3 = [
                    "a": n2.base64EncodedString(),
                    "b": eHash.base64EncodedString(),
                    "e": m3hmac.base64EncodedString(),
                ]
                return (httpResponse(url: url), try JSONEncoder().encode(m3))

            case ("POST", "/register/ca"):
                let m4 = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
                let n1 = Data(base64Encoded: m4["a"]!)!
                let rHash = Data(base64Encoded: m4["b"]!)!
                let wrappedRs = Data(base64Encoded: m4["d"]!)!
                let m4hmac = Data(base64Encoded: m4["e"]!)!

                sim.lock.lock()
                let authKey = sim.authKey
                let keyWrapKey = sim.keyWrapKey
                let n2 = sim.n2
                let ya = sim.ya
                let eHash = sim.eHash
                let m3hmac = sim.m3hmac
                sim.lock.unlock()

                let expectedM4 = RegistrationCrypto.hmacSHA256(
                    key: authKey,
                    message: n2 + eHash + m3hmac + n1 + rHash + wrappedRs
                )
                guard expectedM4 == m4hmac else {
                    return (httpResponse(url: url, statusCode: 403), Data())
                }

                let rs = try RegistrationCrypto.unwrap(wrapped: wrappedRs, authKey: authKey, keyWrapKey: keyWrapKey)
                let psk = RegistrationCrypto.hmacSHA256(key: authKey, message: Data(expectedPIN.utf8))
                let expectedRHash = RegistrationCrypto.hmacSHA256(key: authKey, message: rs + psk + deviceYB + ya)
                guard expectedRHash == rHash else {
                    return (httpResponse(url: url, statusCode: 403), Data(#"{"message":"Wrong PIN"}"#.utf8))
                }

                let wrappedEsCert = try RegistrationCrypto.wrap(
                    data: deviceES + Data(fakeCACertPEM.utf8),
                    authKey: authKey,
                    keyWrapKey: keyWrapKey
                )
                let m5hmac = RegistrationCrypto.hmacSHA256(
                    key: authKey,
                    message: n1 + rHash + wrappedRs + m4hmac + n2 + wrappedEsCert
                )

                sim.lock.lock()
                sim.wrappedEsCert = wrappedEsCert
                sim.m5hmac = m5hmac
                sim.lock.unlock()

                let m5 = [
                    "a": n2.base64EncodedString(),
                    "d": wrappedEsCert.base64EncodedString(),
                    "e": m5hmac.base64EncodedString(),
                ]
                return (httpResponse(url: url), try JSONEncoder().encode(m5))

            case ("POST", "/register"):
                let m6 = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
                let n1 = Data(base64Encoded: m6["a"]!)!
                let wrappedDIDKey = Data(base64Encoded: m6["d"]!)!
                let m6hmac = Data(base64Encoded: m6["e"]!)!

                sim.lock.lock()
                let authKey = sim.authKey
                let keyWrapKey = sim.keyWrapKey
                let n2 = sim.n2
                let wrappedEsCert = sim.wrappedEsCert
                let m5hmac = sim.m5hmac
                sim.lock.unlock()

                let expectedM6 = RegistrationCrypto.hmacSHA256(
                    key: authKey,
                    message: n2 + wrappedEsCert + m5hmac + n1 + wrappedDIDKey
                )
                guard expectedM6 == m6hmac else {
                    return (httpResponse(url: url, statusCode: 403), Data())
                }

                let unwrapped = try RegistrationCrypto.unwrap(wrapped: wrappedDIDKey, authKey: authKey, keyWrapKey: keyWrapKey)
                let text = String(data: unwrapped, encoding: .utf8)!
                sim.lock.lock()
                sim.registeredClientID = String(text.prefix(36))
                sim.registeredPublicKeyPEM = String(text.dropFirst(36))
                sim.lock.unlock()

                return (httpResponse(url: url, statusCode: 204), Data())

            default:
                return (httpResponse(url: url, statusCode: 404), Data())
            }
        }

        let regSession = RegistrationSession(session: URLSession(configuration: MockURLProtocol.makeConfiguration()))
        let pending = try await regSession.startPairing(address: host)
        #expect(pending.serialNumber == "Q10012345")
        #expect(pending.modelName == "QUADERNO A4")

        let creds = try await regSession.completePairing(pin: expectedPIN, state: pending)
        #expect(creds.serialNumber == "Q10012345")
        #expect(creds.caCertificatePEM == fakeCACertPEM)
        #expect(creds.clientID == sim.registeredClientID)
        #expect(sim.registeredPublicKeyPEM?.hasPrefix("-----BEGIN PUBLIC KEY-----") == true)
    }

    @Test("QuadernoClient auth, auto-reauth on 401, list (>1300 fallback), upload, download, and mutations")
    func clientOperationsAndFallback() async throws {
        let host = "client-test-\(UUID().uuidString.prefix(8)).local"
        defer { MockURLProtocol.unregister(host: host) }

        let keyPair = try RegistrationCrypto.generateRSA2048KeyPair()
        let creds = QuadernoCredentials(
            displayName: "Test Quaderno",
            lastKnownAddress: host,
            clientID: "test-client-123",
            privateKeyPEM: keyPair.privateKeyPEM
        )

        final class ServerState: @unchecked Sendable {
            let lock = NSLock()
            var authCount = 0
            var forceOne401 = true
            var simulateTruncation = false
            var uploadedBytes: Data?
            var lastMovedPayload: [String: String]?
            var openedDoc: String?
            var deletedIDs: [String] = []

            func setSimulateTruncation(_ value: Bool) {
                lock.withLock { simulateTruncation = value }
            }
        }
        let state = ServerState()

        MockURLProtocol.register(host: host) { request in
            let url = request.url!
            let path = url.path(percentEncoded: true)
            let method = request.httpMethod ?? "GET"

            if method == "GET" && path == "/auth/nonce/test-client-123" {
                return (httpResponse(url: url), Data(#"{"nonce":"nonce-abc-123"}"#.utf8))
            }
            if method == "PUT" && path == "/auth" {
                state.lock.lock()
                state.authCount += 1
                let count = state.authCount
                state.lock.unlock()
                return (
                    httpResponse(
                        url: url,
                        statusCode: 204,
                        headers: ["Set-Cookie": "Credentials=tok-\(count)==; Path=/; HttpOnly"]
                    ),
                    Data()
                )
            }

            // Require valid cookie
            guard let cookie = request.value(forHTTPHeaderField: "Cookie"),
                  cookie.hasPrefix("Credentials=tok-") else {
                return (httpResponse(url: url, statusCode: 401), Data())
            }

            // Simulate expired session once to test transparent re-auth
            state.lock.lock()
            let should401 = state.forceOne401 && path == "/documents2"
            if should401 { state.forceOne401 = false }
            let truncated = state.simulateTruncation
            state.lock.unlock()
            if should401 {
                return (httpResponse(url: url, statusCode: 401), Data())
            }

            switch (method, path) {
            case ("GET", "/documents2"):
                if truncated {
                    // count=1500 != entry_list.count=1 triggers recursive fallback
                    let body = #"{"count":"1500","entry_list":[{"entry_id":"d1","entry_name":"A.pdf","entry_path":"Document/A.pdf","entry_type":"document"}]}"#
                    return (httpResponse(url: url), Data(body.utf8))
                }
                let body = """
                {"count":"2","entry_list":[
                  {"entry_id":"f-books","entry_name":"Books","entry_path":"Document/Books","entry_type":"folder"},
                  {"entry_id":"d-dune","entry_name":"Dune.pdf","entry_path":"Document/Books/Dune.pdf","entry_type":"document","file_size":"1024","total_page":"100","current_page":"25"}
                ]}
                """
                return (httpResponse(url: url), Data(body.utf8))

            case ("GET", let p) where p.hasPrefix("/resolve/entry/path/"):
                let encoded = String(p.dropFirst("/resolve/entry/path/".count))
                if encoded == "Document" {
                    let body = #"{"entry_id":"root-id","entry_name":"Document","entry_path":"Document","entry_type":"folder"}"#
                    return (httpResponse(url: url), Data(body.utf8))
                }
                if encoded == "Document%2FBooks" {
                    let body = #"{"entry_id":"f-books","entry_name":"Books","entry_path":"Document/Books","entry_type":"folder"}"#
                    return (httpResponse(url: url), Data(body.utf8))
                }
                return (httpResponse(url: url, statusCode: 404), Data(#"{"message":"not found"}"#.utf8))

            case ("GET", "/folders/root-id/entries2"):
                let body = #"{"entry_list":[{"entry_id":"d-rec","entry_name":"Recovered.pdf","entry_path":"Document/Recovered.pdf","entry_type":"document"}]}"#
                return (httpResponse(url: url), Data(body.utf8))

            case ("POST", "/documents2"):
                return (httpResponse(url: url), Data(#"{"document_id":"new-doc-id"}"#.utf8))

            case ("PUT", "/documents/new-doc-id/file"):
                state.lock.lock()
                state.uploadedBytes = request.httpBody
                state.lock.unlock()
                return (httpResponse(url: url, statusCode: 204), Data())

            case ("GET", "/documents/d-dune/file"):
                let pdf = Data("%PDF-1.4 fake-pdf-bytes".utf8)
                return (
                    httpResponse(
                        url: url,
                        headers: [
                            "Content-Type": "application/pdf",
                            "Content-Length": "\(pdf.count)",
                        ]
                    ),
                    pdf
                )

            case ("PUT", "/documents/d-dune"):
                let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
                state.lock.lock()
                state.lastMovedPayload = body
                state.lock.unlock()
                return (httpResponse(url: url, statusCode: 204), Data())

            case ("PUT", "/viewer/controls/open2"):
                state.lock.lock()
                state.openedDoc = String(data: request.httpBody ?? Data(), encoding: .utf8)
                state.lock.unlock()
                return (httpResponse(url: url, statusCode: 204), Data())

            case ("DELETE", "/documents/d-dune"):
                state.lock.lock()
                state.deletedIDs.append("d-dune")
                state.lock.unlock()
                return (httpResponse(url: url, statusCode: 204), Data())

            case ("GET", "/system/status/battery"):
                return (httpResponse(url: url), Data(#"{"level":"76","status":"not_charging"}"#.utf8))

            case ("GET", "/system/status/storage"):
                return (httpResponse(url: url), Data(#"{"available":"8000000000","capacity":"16000000000"}"#.utf8))

            case ("GET", "/system/status/firmware_version"):
                return (httpResponse(url: url), Data(#"{"value":"1.6.50.14130"}"#.utf8))

            case ("GET", "/system/configs/owner"):
                return (httpResponse(url: url), Data(#"{"value":"Reader"}"#.utf8))

            case ("GET", "/system/status/mac_address"):
                return (httpResponse(url: url), Data(#"{"value":"AA:BB:CC:DD:EE:FF"}"#.utf8))

            default:
                return (httpResponse(url: url, statusCode: 404), Data())
            }
        }

        let client = QuadernoClient(
            credentials: creds,
            sessionConfiguration: MockURLProtocol.makeConfiguration()
        )

        // List triggers initial auth + forced 401 + automatic re-auth
        let entries = try await client.listAllEntries()
        #expect(entries.count == 2)
        #expect(state.authCount == 2)

        // Test >1300 truncation fallback to recursive traversal
        state.setSimulateTruncation(true)
        let fallbackEntries = try await client.listAllEntries()
        #expect(fallbackEntries.map(\.entryName) == ["Recovered.pdf"])

        // Test upload
        let pdfPayload = Data("%PDF-1.7 hello".utf8)
        let uploadedID = try await client.uploadDocument(data: pdfPayload, remotePath: "Document/Books/New Book.pdf")
        #expect(uploadedID == "new-doc-id")
        let uploadedRaw = try #require(state.uploadedBytes)
        let uploadedStr = String(decoding: uploadedRaw, as: UTF8.self)
        #expect(uploadedStr.contains("filename=\"New+Book.pdf\""))
        #expect(uploadedStr.contains("%PDF-1.7 hello"))

        // Test download
        let downloaded = try await client.downloadDocumentData(id: "d-dune")
        #expect(downloaded == Data("%PDF-1.4 fake-pdf-bytes".utf8))

        // Test move/rename, open on device, delete, status
        try await client.moveOrRenameDocument(id: "d-dune", destinationFolderID: "root-id", newFileName: "Dune2.pdf")
        #expect(state.lastMovedPayload == ["parent_folder_id": "root-id", "file_name": "Dune2.pdf"])

        try await client.openDocumentOnDevice(id: "d-dune", page: 12)
        #expect(state.openedDoc?.contains("\"d-dune\"") == true)

        try await client.deleteDocument(id: "d-dune")
        #expect(state.deletedIDs == ["d-dune"])

        let status = try await client.fetchDeviceStatus()
        #expect(status.battery.level == 76)
        #expect(status.storage.usedBytes == 8_000_000_000)
        #expect(status.firmwareVersion == "1.6.50.14130")
    }
}
