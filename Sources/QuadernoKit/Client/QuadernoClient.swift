import Foundation

/// Authenticated HTTPS REST client for the Fujitsu Quaderno A4 Gen 1 (port 8443).
public actor QuadernoClient {
    public let credentials: QuadernoCredentials
    public private(set) var host: String
    private let session: URLSession
    private let delegate: QuadernoSessionDelegate
    private var credentialsCookie: String?

    public init(
        credentials: QuadernoCredentials,
        host: String? = nil,
        sessionConfiguration: URLSessionConfiguration? = nil,
        allowUntrustedCertificate: Bool = true
    ) {
        self.credentials = credentials
        self.host = host ?? credentials.lastKnownAddress
        self.delegate = QuadernoSessionDelegate(
            caCertificatePEM: credentials.caCertificatePEM,
            allowUntrustedCertificate: allowUntrustedCertificate
        )
        let config = sessionConfiguration ?? URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false // We manage the non-standard Credentials cookie manually
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func updateHost(_ newHost: String) {
        self.host = newHost
    }

    // MARK: - Authentication

    /// Performs RSA-SHA256 challenge-response authentication (`GET /auth/nonce/{id}` + `PUT /auth`).
    public func authenticate() async throws {
        let nonceURL = try QuadernoURLBuilder.apiURL(host: host, path: "/auth/nonce/\(credentials.clientID)")
        var nonceReq = URLRequest(url: nonceURL)
        nonceReq.httpMethod = "GET"

        let (nonceData, nonceResp) = try await performRaw(nonceReq)
        guard (200..<300).contains(nonceResp.statusCode) else {
            throw QuadernoError.authenticationFailed(
                Self.extractErrorMessage(from: nonceData, fallback: "Failed to fetch auth nonce (HTTP \(nonceResp.statusCode))")
            )
        }

        struct NonceResponse: Decodable { let nonce: String }
        let nonce: String
        do {
            nonce = try JSONDecoder().decode(NonceResponse.self, from: nonceData).nonce
        } catch {
            throw QuadernoError.decodingError("Invalid nonce payload: \(error.localizedDescription)")
        }

        let signedNonce = try RegistrationCrypto.signNonce(nonce, privateKeyPEM: credentials.privateKeyPEM)

        let authURL = try QuadernoURLBuilder.apiURL(host: host, path: "/auth")
        var authReq = URLRequest(url: authURL)
        authReq.httpMethod = "PUT"
        authReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authReq.httpBody = try JSONEncoder().encode([
            "client_id": credentials.clientID,
            "nonce_signed": signedNonce,
        ])

        let (authData, authResp) = try await performRaw(authReq)
        guard (200..<300).contains(authResp.statusCode) else {
            throw QuadernoError.authenticationFailed(
                Self.extractErrorMessage(from: authData, fallback: "Device rejected signature (HTTP \(authResp.statusCode))")
            )
        }

        guard let cookie = Self.extractCredentialsCookie(from: authResp) else {
            throw QuadernoError.authenticationFailed("Device did not return a Credentials cookie")
        }
        self.credentialsCookie = cookie
    }

    public func ping() async -> Bool {
        do {
            _ = try await authenticatedRequest(method: "GET", path: "/ping")
            return true
        } catch {
            return false
        }
    }

    // MARK: - Library Browsing

    private struct EntryListResponse: Decodable {
        let count: FlexibleInt?
        let entryList: [QuadernoEntry]

        private enum CodingKeys: String, CodingKey {
            case count
            case entryList = "entry_list"
        }
    }

    /// Lists all folders and documents under `rootPath` (default `"Document"`).
    /// Uses fast single-shot `/documents2?entry_type=all` and automatically falls back
    /// to recursive folder traversal if the device truncates results (>1,300 items).
    public func listAllEntries(rootPath: String = "Document") async throws -> [QuadernoEntry] {
        let data = try await authenticatedRequest(method: "GET", path: "/documents2?entry_type=all")
        let response = try decode(EntryListResponse.self, from: data)

        if let reportedCount = response.count?.value, reportedCount != response.entryList.count {
            return try await listEntriesRecursively(path: rootPath)
        }

        return response.entryList.filter { entry in
            entry.entryPath == rootPath || entry.entryPath.hasPrefix(rootPath + "/")
        }
    }

    /// Recursively traverses a folder using `/folders/{id}/entries2`.
    public func listEntriesRecursively(path: String = "Document") async throws -> [QuadernoEntry] {
        let root = try await resolveEntry(path: path)
        var collected: [QuadernoEntry] = []

        func walk(_ entry: QuadernoEntry) async throws {
            if entry.entryPath != path {
                collected.append(entry)
            }
            guard entry.isFolder else { return }
            let data = try await authenticatedRequest(method: "GET", path: "/folders/\(entry.entryID)/entries2")
            let children = try decode(EntryListResponse.self, from: data).entryList
            for child in children {
                try await walk(child)
            }
        }

        try await walk(root)
        return collected
    }

    /// Resolves a remote path (e.g. `"Document/Books/Dune.pdf"`) to its `QuadernoEntry` metadata.
    public func resolveEntry(path: String) async throws -> QuadernoEntry {
        let encoded = QuadernoURLBuilder.quotePlus(path)
        do {
            let data = try await authenticatedRequest(method: "GET", path: "/resolve/entry/path/\(encoded)")
            return try decode(QuadernoEntry.self, from: data)
        } catch QuadernoError.httpError(let code, _) where code == 404 {
            throw QuadernoError.objectNotFound(path)
        }
    }

    // MARK: - Folder & Book Mutations

    /// Creates a folder at `remotePath` (creating missing intermediate folders recursively).
    @discardableResult
    public func createFolder(path remotePath: String) async throws -> QuadernoEntry {
        let normalized = Self.normalizeRemotePath(remotePath)
        if let existing = try? await resolveEntry(path: normalized), existing.isFolder {
            return existing
        }

        let components = normalized.split(separator: "/").map(String.init)
        guard components.count >= 2 else {
            return try await resolveEntry(path: normalized)
        }

        let folderName = components.last!
        let parentPath = components.dropLast().joined(separator: "/")

        let parent: QuadernoEntry
        if let resolvedParent = try? await resolveEntry(path: parentPath) {
            parent = resolvedParent
        } else {
            parent = try await createFolder(path: parentPath)
        }

        let body = try JSONEncoder().encode([
            "folder_name": folderName,
            "parent_folder_id": parent.entryID,
        ])
        _ = try await authenticatedRequest(method: "POST", path: "/folders2", body: body)
        return try await resolveEntry(path: normalized)
    }

    /// Uploads a local PDF file to `remoteFolderPath` (e.g. `"Document/Books"`).
    /// Returns the created or overwritten document's `entry_id`.
    @discardableResult
    public func uploadDocument(
        fileURL: URL,
        remoteFolderPath: String,
        remoteFileName: String? = nil,
        overwrite: Bool = true,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> String {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw QuadernoError.invalidFile("Could not read \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
        let fileName = remoteFileName ?? fileURL.lastPathComponent
        let cleanFolder = Self.normalizeRemotePath(remoteFolderPath)
        let remotePath = "\(cleanFolder)/\(fileName)"
        return try await uploadDocument(
            data: data,
            remotePath: remotePath,
            overwrite: overwrite,
            onProgress: onProgress
        )
    }

    /// Uploads raw PDF bytes to `remotePath` (e.g. `"Document/Books/Dune.pdf"`).
    @discardableResult
    public func uploadDocument(
        data fileData: Data,
        remotePath: String,
        overwrite: Bool = true,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> String {
        let normalized = Self.normalizeRemotePath(remotePath)
        let components = normalized.split(separator: "/").map(String.init)
        guard components.count >= 2 else {
            throw QuadernoError.invalidFile("Remote path must be inside Document/: \(remotePath)")
        }
        let fileName = components.last!
        let parentPath = components.dropLast().joined(separator: "/")

        let docID: String
        if let existing = try? await resolveEntry(path: normalized), existing.isDocument {
            guard overwrite else {
                throw QuadernoError.invalidFile("A book named \"\(fileName)\" already exists in \(parentPath)")
            }
            docID = existing.entryID
        } else {
            let parentFolder = try await createFolder(path: parentPath)
            let createBody = try JSONEncoder().encode([
                "file_name": fileName,
                "parent_folder_id": parentFolder.entryID,
                "document_source": "",
            ])
            let createdData = try await authenticatedRequest(method: "POST", path: "/documents2", body: createBody)
            struct CreateDocResponse: Decodable {
                let documentID: String
                private enum CodingKeys: String, CodingKey { case documentID = "document_id" }
            }
            docID = try decode(CreateDocResponse.self, from: createdData).documentID
        }

        let multipart = MultipartFormData()
        let multipartBody = multipart.buildFileBody(fileName: fileName, fileData: fileData)

        _ = try await authenticatedUpload(
            path: "/documents/\(docID)/file",
            contentType: multipart.contentTypeHeader,
            bodyData: multipartBody,
            onProgress: onProgress
        )
        return docID
    }

    /// Downloads a PDF document by `entry_id` into memory, reporting progress if Content-Length is provided.
    public func downloadDocumentData(
        id documentID: String,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        if credentialsCookie == nil {
            try await authenticate()
        }

        do {
            return try await performDownloadData(id: documentID, onProgress: onProgress)
        } catch QuadernoError.httpError(let code, _) where code == 401 {
            try await authenticate()
            return try await performDownloadData(id: documentID, onProgress: onProgress)
        }
    }

    /// Downloads a PDF document by `entry_id` directly to a local file URL.
    public func downloadDocument(
        id documentID: String,
        to destinationURL: URL,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let data = try await downloadDocumentData(id: documentID, onProgress: onProgress)
        let dir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: destinationURL, options: .atomic)
    }

    /// Moves and/or renames a document (`PUT /documents/{id}`).
    public func moveOrRenameDocument(
        id documentID: String,
        destinationFolderID: String,
        newFileName: String? = nil
    ) async throws {
        var payload: [String: String] = ["parent_folder_id": destinationFolderID]
        if let newFileName, !newFileName.isEmpty {
            payload["file_name"] = newFileName
        }
        let body = try JSONEncoder().encode(payload)
        _ = try await authenticatedRequest(method: "PUT", path: "/documents/\(documentID)", body: body)
    }

    /// Copies a document to a destination folder, optionally with a new filename (`POST /documents/{id}/copy`).
    public func copyDocument(
        id documentID: String,
        destinationFolderID: String,
        newFileName: String? = nil
    ) async throws {
        var payload: [String: String] = ["parent_folder_id": destinationFolderID]
        if let newFileName, !newFileName.isEmpty {
            payload["file_name"] = newFileName
        }
        let body = try JSONEncoder().encode(payload)
        _ = try await authenticatedRequest(method: "POST", path: "/documents/\(documentID)/copy", body: body)
    }

    /// Deletes a document by `entry_id`.
    public func deleteDocument(id documentID: String) async throws {
        _ = try await authenticatedRequest(method: "DELETE", path: "/documents/\(documentID)")
    }

    /// Deletes a folder by `entry_id`.
    public func deleteFolder(id folderID: String) async throws {
        _ = try await authenticatedRequest(method: "DELETE", path: "/folders/\(folderID)")
    }

    /// Instructs the Quaderno to open the specified document at `page` (1-based).
    public func openDocumentOnDevice(id documentID: String, page: Int = 1) async throws {
        struct OpenPayload: Encodable {
            let document_id: String
            let page: Int
        }
        let body = try JSONEncoder().encode(OpenPayload(document_id: documentID, page: max(1, page)))
        _ = try await authenticatedRequest(method: "PUT", path: "/viewer/controls/open2", body: body)
    }

    // MARK: - Device Status & Utilities

    public func getBattery() async throws -> BatteryStatus {
        let data = try await authenticatedRequest(method: "GET", path: "/system/status/battery")
        return try decode(BatteryStatus.self, from: data)
    }

    public func getStorage() async throws -> StorageStatus {
        let data = try await authenticatedRequest(method: "GET", path: "/system/status/storage")
        return try decode(StorageStatus.self, from: data)
    }

    public func getFirmwareVersion() async throws -> String {
        let data = try await authenticatedRequest(method: "GET", path: "/system/status/firmware_version")
        return try decode(ValueResponse.self, from: data).value
    }

    public func getOwner() async throws -> String {
        let data = try await authenticatedRequest(method: "GET", path: "/system/configs/owner")
        return try decode(ValueResponse.self, from: data).value
    }

    public func getMacAddress() async throws -> String {
        let data = try await authenticatedRequest(method: "GET", path: "/system/status/mac_address")
        return try decode(ValueResponse.self, from: data).value
    }

    /// Fetches battery, storage, firmware, owner, and MAC address in one call.
    public func fetchDeviceStatus() async throws -> DeviceStatusSnapshot {
        let battery = try await getBattery()
        let storage = try await getStorage()
        let firmware = try? await getFirmwareVersion()
        let owner = try? await getOwner()
        let mac = try? await getMacAddress()
        return DeviceStatusSnapshot(
            battery: battery,
            storage: storage,
            firmwareVersion: firmware,
            owner: owner,
            macAddress: mac
        )
    }

    /// Synchronizes the Quaderno's system clock to the Mac's UTC time.
    public func syncDateTime(_ date: Date = Date()) async throws {
        let body = try JSONEncoder().encode(["value": QuadernoDateParser.formatUTC(date)])
        _ = try await authenticatedRequest(method: "PUT", path: "/system/configs/datetime", body: body)
    }

    /// Captures a JPEG screenshot of the Quaderno's current e-ink display.
    public func takeScreenshot() async throws -> Data {
        try await authenticatedRequest(method: "GET", path: "/system/controls/screen_shot2?query=jpeg")
    }

    // MARK: - Internal Request Plumbing

    private struct ValueResponse: Decodable {
        let value: String
    }

    private func authenticatedRequest(
        method: String,
        path: String,
        body: Data? = nil,
        contentType: String = "application/json",
        allowReauth: Bool = true
    ) async throws -> Data {
        if credentialsCookie == nil {
            try await authenticate()
        }

        let url = try QuadernoURLBuilder.apiURL(host: host, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let cookie = credentialsCookie {
            request.setValue("Credentials=\(cookie)", forHTTPHeaderField: "Cookie")
        }
        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }

        let (data, http) = try await performRaw(request)
        if http.statusCode == 401 && allowReauth {
            try await authenticate()
            return try await authenticatedRequest(
                method: method,
                path: path,
                body: body,
                contentType: contentType,
                allowReauth: false
            )
        }

        guard (200..<300).contains(http.statusCode) else {
            throw QuadernoError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data, fallback: "")
            )
        }
        return data
    }

    private func authenticatedUpload(
        path: String,
        contentType: String,
        bodyData: Data,
        onProgress: (@Sendable (Double) -> Void)?,
        allowReauth: Bool = true
    ) async throws -> Data {
        if credentialsCookie == nil {
            try await authenticate()
        }

        let url = try QuadernoURLBuilder.apiURL(host: host, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if let cookie = credentialsCookie {
            request.setValue("Credentials=\(cookie)", forHTTPHeaderField: "Cookie")
        }

        let (data, http) = try await performUpload(request: request, bodyData: bodyData, onProgress: onProgress)
        if http.statusCode == 401 && allowReauth {
            try await authenticate()
            return try await authenticatedUpload(
                path: path,
                contentType: contentType,
                bodyData: bodyData,
                onProgress: onProgress,
                allowReauth: false
            )
        }

        guard (200..<300).contains(http.statusCode) else {
            throw QuadernoError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: data, fallback: "")
            )
        }
        onProgress?(1.0)
        return data
    }

    private func performUpload(
        request: URLRequest,
        bodyData: Data,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: request, from: bodyData) { data, response, error in
                if let error {
                    continuation.resume(throwing: QuadernoError.networkError(error.localizedDescription))
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: QuadernoError.networkError("Invalid HTTP response"))
                    return
                }
                continuation.resume(returning: (data ?? Data(), http))
            }
            if let onProgress {
                delegate.registerUploadProgress(taskIdentifier: task.taskIdentifier, handler: onProgress)
            }
            task.resume()
        }
    }

    private func performDownloadData(
        id documentID: String,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> Data {
        let url = try QuadernoURLBuilder.apiURL(host: host, path: "/documents/\(documentID)/file")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let cookie = credentialsCookie {
            request.setValue("Credentials=\(cookie)", forHTTPHeaderField: "Cookie")
        }

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw QuadernoError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw QuadernoError.networkError("Invalid HTTP response during download")
        }
        guard (200..<300).contains(http.statusCode) else {
            var errData = Data()
            for try await byte in bytes {
                errData.append(byte)
                if errData.count >= 2048 { break }
            }
            throw QuadernoError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: errData, fallback: "")
            )
        }

        let expectedLength = http.expectedContentLength
        var buffer = Data()
        if expectedLength > 0 && expectedLength < 500_000_000 {
            buffer.reserveCapacity(Int(expectedLength))
        }

        var lastReported = 0.0
        var chunk = [UInt8]()
        chunk.reserveCapacity(65_536)

        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count >= 65_536 {
                buffer.append(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                if expectedLength > 0, let onProgress {
                    let progress = min(Double(buffer.count) / Double(expectedLength), 1.0)
                    if progress - lastReported >= 0.02 {
                        lastReported = progress
                        onProgress(progress)
                    }
                }
            }
        }
        if !chunk.isEmpty {
            buffer.append(contentsOf: chunk)
        }
        onProgress?(1.0)
        return buffer
    }

    private func performRaw(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw QuadernoError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw QuadernoError.networkError("Invalid HTTP response")
        }
        return (data, http)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw QuadernoError.decodingError("Failed to decode \(T.self): \(error.localizedDescription)")
        }
    }

    /// Parses `Set-Cookie: Credentials=<token>; ...` safely (even if `<token>` contains `=`).
    public static func extractCredentialsCookie(from response: HTTPURLResponse) -> String? {
        for (rawKey, rawValue) in response.allHeaderFields {
            guard let key = rawKey as? String, key.lowercased() == "set-cookie",
                  let headerValue = rawValue as? String else { continue }
            for segment in headerValue.components(separatedBy: ";") {
                let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("Credentials=") {
                    let token = String(trimmed.dropFirst("Credentials=".count))
                    if !token.isEmpty {
                        return token
                    }
                }
            }
        }
        return nil
    }

    public static func normalizeRemotePath(_ path: String) -> String {
        var cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        if cleaned.isEmpty { return "Document" }
        if cleaned == "Document" || cleaned.hasPrefix("Document/") {
            return cleaned
        }
        return "Document/\(cleaned)"
    }

    private static func extractErrorMessage(from data: Data, fallback: String) -> String {
        if let dict = try? JSONDecoder().decode([String: String].self, from: data),
           let msg = dict["message"] ?? dict["error_description"] ?? dict["error"], !msg.isEmpty {
            return msg
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? fallback : raw
    }
}
