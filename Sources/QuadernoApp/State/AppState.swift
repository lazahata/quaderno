import AppKit
import Foundation
import Observation
import QuadernoKit

public enum SidebarSelection: Hashable, Sendable {
    case allBooks
    case recent
    case unread
    case folder(String) // entryPath, e.g. "Document" or "Document/Books"
}

public enum BookSortField: String, CaseIterable, Identifiable, Sendable {
    case title = "Title"
    case modifiedDate = "Date Modified"
    case fileSize = "Size"
    case readingProgress = "Progress"
    case author = "Author"

    public var id: String { rawValue }
}

public enum BrowserViewMode: String, CaseIterable, Identifiable, Sendable {
    case list = "List"
    case grid = "Grid"

    public var id: String { rawValue }
}

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(String)
    case connected(QuadernoCredentials)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var activeCredentials: QuadernoCredentials? {
        if case .connected(let creds) = self { return creds }
        return nil
    }
}

/// Central observable state for the Quaderno Manager macOS application.
@MainActor
@Observable
public final class AppState {
    // MARK: - Services
    public let credentialStore = CredentialStore()
    public let discovery = BonjourDiscovery()
    public let transferManager = TransferManager()
    private var client: QuadernoClient?

    // MARK: - Connection & Discovery
    public var connectionState: ConnectionState = .disconnected
    public var savedDevices: [QuadernoCredentials] = []
    public var discoveredDevices: [DiscoveredDevice] = []
    public var isDiscovering: Bool = false

    // MARK: - Library
    public var entries: [QuadernoEntry] = []
    public var folderTree: FolderNode = FolderNode(entryID: nil, name: "Document", path: "Document")
    public var deviceStatus: DeviceStatusSnapshot?
    public var isRefreshingLibrary: Bool = false
    public var lastSyncedAt: Date?

    // MARK: - Navigation & Filtering
    public var sidebarSelection: SidebarSelection = .allBooks
    public var selectedBookIDs: Set<String> = []
    public var searchText: String = ""
    public var sortField: BookSortField = .modifiedDate
    public var sortAscending: Bool = false
    public var viewMode: BrowserViewMode = .list
    public var showInspector: Bool = true

    // MARK: - Sheets & Feedback
    public var showConnectionSheet: Bool = false
    public var showPairingSheet: Bool = false
    public var pairingPrefillAddress: String = ""
    public var showImportSheet: Bool = false
    public var showNewFolderSheet: Bool = false
    public var newFolderParentPath: String = "Document"
    public var bookToRenameOrMove: QuadernoEntry?
    public var showTransferPopover: Bool = false
    public var errorBanner: String?
    public var toastMessage: String?

    // MARK: - PDF Preview Cache
    public private(set) var cachedPreviewURLs: [String: URL] = [:]
    public private(set) var loadingPreviewID: String?
    private let previewCacheDir: URL

    public init() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuadernoManagerPreviewCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        self.previewCacheDir = tempDir
        reloadSavedDevices()
        startDiscovery()
    }

    // MARK: - Derived Properties

    public var allDocuments: [QuadernoEntry] {
        entries.filter(\.isDocument)
    }

    public var allFolders: [QuadernoEntry] {
        entries.filter(\.isFolder)
    }

    public var unreadCount: Int {
        allDocuments.filter(\.isUnread).count
    }

    public var recentCount: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? .distantPast
        return allDocuments.filter { ($0.modifiedDate ?? $0.createdDate ?? .distantPast) >= cutoff }.count
    }

    public var currentFolderPathForActions: String {
        switch sidebarSelection {
        case .folder(let path):
            return path
        default:
            return "Document"
        }
    }

    public var currentHeaderTitle: String {
        switch sidebarSelection {
        case .allBooks: return "All Books"
        case .recent: return "Recently Modified"
        case .unread: return "Unread"
        case .folder(let path):
            return path == "Document" ? "Document (Root)" : String(path.split(separator: "/").last ?? Substring(path))
        }
    }

    public var filteredBooks: [QuadernoEntry] {
        var result = allDocuments

        switch sidebarSelection {
        case .allBooks:
            break
        case .recent:
            let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? .distantPast
            result = result.filter { ($0.modifiedDate ?? $0.createdDate ?? .distantPast) >= cutoff }
        case .unread:
            result = result.filter(\.isUnread)
        case .folder(let folderPath):
            result = result.filter { $0.parentPath == folderPath }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter { entry in
                entry.displayTitle.localizedCaseInsensitiveContains(query)
                    || entry.entryName.localizedCaseInsensitiveContains(query)
                    || (entry.author?.localizedCaseInsensitiveContains(query) ?? false)
                    || entry.entryPath.localizedCaseInsensitiveContains(query)
            }
        }

        result.sort { lhs, rhs in
            let ordered: Bool
            switch sortField {
            case .title:
                ordered = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
            case .author:
                ordered = (lhs.author ?? "").localizedStandardCompare(rhs.author ?? "") == .orderedAscending
            case .modifiedDate:
                let ld = lhs.modifiedDate ?? lhs.createdDate ?? .distantPast
                let rd = rhs.modifiedDate ?? rhs.createdDate ?? .distantPast
                ordered = ld < rd
            case .fileSize:
                ordered = (lhs.fileSize ?? 0) < (rhs.fileSize ?? 0)
            case .readingProgress:
                ordered = (lhs.readingProgress ?? -1) < (rhs.readingProgress ?? -1)
            }
            return sortAscending ? ordered : !ordered
        }
        return result
    }

    public var selectedBooks: [QuadernoEntry] {
        let lookup = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return selectedBookIDs.compactMap { lookup[$0] }.filter(\.isDocument)
    }

    public var primarySelectedBook: QuadernoEntry? {
        guard selectedBookIDs.count == 1, let id = selectedBookIDs.first else { return nil }
        return entries.first(where: { $0.id == id && $0.isDocument })
    }

    public var folderPathsSorted: [String] {
        var paths = Set<String>(["Document"])
        for folder in allFolders {
            paths.insert(folder.entryPath)
        }
        return paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: - Discovery & Credentials

    public func startDiscovery() {
        isDiscovering = true
        discovery.start { [weak self] devices in
            Task { @MainActor [weak self] in
                self?.discoveredDevices = devices
            }
        }
    }

    public func stopDiscovery() {
        isDiscovering = false
        discovery.stop()
    }

    public func reloadSavedDevices() {
        do {
            savedDevices = try credentialStore.loadAll()
        } catch {
            reportError(error)
        }
    }

    public func saveAndConnect(_ credentials: QuadernoCredentials, overrideAddress: String? = nil) async {
        var updated = credentials
        if let overrideAddress, !overrideAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.lastKnownAddress = overrideAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var saveError: Error?
        do {
            try credentialStore.save(updated)
            reloadSavedDevices()
        } catch {
            saveError = error
        }
        await connect(to: updated)
        if let saveError, errorBanner == nil {
            reportError(saveError)
        }
    }

    public func deleteSavedDevice(_ credentials: QuadernoCredentials) {
        do {
            try credentialStore.delete(id: credentials.id)
            if connectionState.activeCredentials?.id == credentials.id {
                disconnect()
            }
            reloadSavedDevices()
        } catch {
            reportError(error)
        }
    }

    // MARK: - Connection Lifecycle

    public func connect(to credentials: QuadernoCredentials, overrideAddress: String? = nil) async {
        let targetHost = overrideAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = (targetHost?.isEmpty == false ? targetHost! : credentials.lastKnownAddress)
        guard !host.isEmpty else {
            errorBanner = "Please enter an IP address or hostname for your Quaderno."
            return
        }

        errorBanner = nil
        connectionState = .connecting(host)
        let newClient = QuadernoClient(credentials: credentials, host: host)

        do {
            try await newClient.authenticate()
            self.client = newClient

            var persisted = credentials
            if persisted.lastKnownAddress != host {
                persisted.lastKnownAddress = host
                try? credentialStore.save(persisted)
                reloadSavedDevices()
            }

            connectionState = .connected(persisted)
            showConnectionSheet = false
            await refreshAll()
        } catch {
            connectionState = .disconnected
            self.client = nil
            reportError(error)
        }
    }

    public func disconnect() {
        client = nil
        connectionState = .disconnected
        entries = []
        folderTree = FolderNode(entryID: nil, name: "Document", path: "Document")
        deviceStatus = nil
        selectedBookIDs = []
        sidebarSelection = .allBooks
    }

    // MARK: - Library & Status Loading

    public func refreshAll() async {
        guard let client else { return }
        isRefreshingLibrary = true
        errorBanner = nil
        defer { isRefreshingLibrary = false }

        do {
            async let entriesTask = client.listAllEntries()
            async let statusTask = client.fetchDeviceStatus()
            let (fetchedEntries, fetchedStatus) = try await (entriesTask, statusTask)
            self.entries = fetchedEntries
            self.folderTree = FolderNode.buildTree(from: fetchedEntries)
            self.deviceStatus = fetchedStatus
            self.lastSyncedAt = Date()
        } catch {
            reportError(error)
        }
    }

    public func refreshLibraryOnly() async {
        guard let client else { return }
        isRefreshingLibrary = true
        defer { isRefreshingLibrary = false }
        do {
            let fetched = try await client.listAllEntries()
            self.entries = fetched
            self.folderTree = FolderNode.buildTree(from: fetched)
            self.lastSyncedAt = Date()
        } catch {
            reportError(error)
        }
    }

    // MARK: - Book & Folder Operations

    public func uploadPDFs(from urls: [URL], toFolderPath folderPath: String? = nil) {
        guard let client else {
            errorBanner = QuadernoError.notAuthenticated.localizedDescription
            return
        }
        let targetFolder = folderPath ?? currentFolderPathForActions
        let pdfURLs = collectPDFURLs(from: urls)

        guard !pdfURLs.isEmpty else {
            errorBanner = "Only PDF files can be uploaded to the Quaderno A4 Gen 1."
            return
        }

        showTransferPopover = true
        for fileURL in pdfURLs {
            let fileName = fileURL.lastPathComponent
            let remotePath = "\(QuadernoClient.normalizeRemotePath(targetFolder))/\(fileName)"
            transferManager.addTransfer(
                kind: .upload,
                fileName: fileName,
                remotePath: remotePath,
                localURL: fileURL,
                operation: { onProgress in
                    _ = try await client.uploadDocument(
                        fileURL: fileURL,
                        remoteFolderPath: targetFolder,
                        overwrite: true,
                        onProgress: onProgress
                    )
                },
                onComplete: { [weak self] in
                    await self?.refreshAll()
                }
            )
        }
    }

    public func downloadBooks(_ books: [QuadernoEntry], toDirectory directoryURL: URL) {
        guard let client else { return }
        guard !books.isEmpty else { return }

        showTransferPopover = true
        for book in books {
            let destURL = directoryURL.appendingPathComponent(book.entryName)
            let docID = book.entryID
            transferManager.addTransfer(
                kind: .download,
                fileName: book.entryName,
                remotePath: book.entryPath,
                localURL: destURL,
                operation: { onProgress in
                    try await client.downloadDocument(id: docID, to: destURL, onProgress: onProgress)
                },
                onComplete: { [weak self] in
                    self?.showToast("Downloaded \(book.entryName)")
                }
            )
        }
    }

    public func createFolder(name: String, parentPath: String) async {
        guard let client else { return }
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !cleanedName.isEmpty else { return }
        let fullPath = "\(QuadernoClient.normalizeRemotePath(parentPath))/\(cleanedName)"

        do {
            _ = try await client.createFolder(path: fullPath)
            await refreshLibraryOnly()
            sidebarSelection = .folder(fullPath)
            showToast("Created folder \"\(cleanedName)\"")
        } catch {
            reportError(error)
        }
    }

    public func moveOrRenameBook(
        _ book: QuadernoEntry,
        destinationFolderPath: String,
        newFileName: String
    ) async {
        guard let client else { return }
        var finalName = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalName.isEmpty else { return }
        if !finalName.lowercased().hasSuffix(".pdf") {
            finalName += ".pdf"
        }

        do {
            let folderEntry = try await client.resolveEntry(path: destinationFolderPath)
            try await client.moveOrRenameDocument(
                id: book.entryID,
                destinationFolderID: folderEntry.entryID,
                newFileName: finalName
            )
            await refreshLibraryOnly()
            showToast("Updated \"\(finalName)\"")
        } catch {
            reportError(error)
        }
    }

    public func duplicateBook(_ book: QuadernoEntry) async {
        guard let client else { return }
        let base = book.entryName.lowercased().hasSuffix(".pdf")
            ? String(book.entryName.dropLast(4))
            : book.entryName
        let copyName = "\(base) Copy.pdf"
        let parentPath = book.parentPath.isEmpty ? "Document" : book.parentPath

        do {
            let folder = try await client.resolveEntry(path: parentPath)
            try await client.copyDocument(
                id: book.entryID,
                destinationFolderID: folder.entryID,
                newFileName: copyName
            )
            await refreshLibraryOnly()
            showToast("Duplicated as \"\(copyName)\"")
        } catch {
            reportError(error)
        }
    }

    public func deleteBooks(_ books: [QuadernoEntry]) async {
        guard let client, !books.isEmpty else { return }
        do {
            for book in books {
                try await client.deleteDocument(id: book.entryID)
                selectedBookIDs.remove(book.entryID)
                cachedPreviewURLs.removeValue(forKey: previewCacheKey(for: book))
            }
            await refreshAll()
            showToast("Deleted \(books.count) \(books.count == 1 ? "book" : "books")")
        } catch {
            reportError(error)
        }
    }

    public func deleteFolder(path: String) async {
        guard let client, path != "Document" else { return }
        do {
            let folder = try await client.resolveEntry(path: path)
            try await client.deleteFolder(id: folder.entryID)
            if sidebarSelection == .folder(path) {
                sidebarSelection = .allBooks
            }
            await refreshAll()
            showToast("Deleted folder \"\(folder.entryName)\"")
        } catch {
            reportError(error)
        }
    }

    public func openOnQuaderno(_ book: QuadernoEntry, page: Int? = nil) async {
        guard let client else { return }
        let targetPage = page ?? max(1, book.currentPage ?? 1)
        do {
            try await client.openDocumentOnDevice(id: book.entryID, page: targetPage)
            showToast("Opened \"\(book.displayTitle)\" on Quaderno (page \(targetPage))")
        } catch {
            reportError(error)
        }
    }

    public func syncDeviceClock() async {
        guard let client else { return }
        do {
            try await client.syncDateTime()
            showToast("Synchronized Quaderno clock to Mac time")
        } catch {
            reportError(error)
        }
    }

    public func captureScreenshot() async {
        guard let client else { return }
        do {
            let jpegData = try await client.takeScreenshot()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.jpeg]
            let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            panel.nameFieldStringValue = "Quaderno-Screenshot-\(timestamp).jpg"
            if panel.runModal() == .OK, let dest = panel.url {
                try jpegData.write(to: dest, options: .atomic)
                NSWorkspace.shared.activateFileViewerSelecting([dest])
                showToast("Saved Quaderno screenshot")
            }
        } catch {
            reportError(error)
        }
    }

    // MARK: - Preview Cache

    public func cachedPreviewURL(for book: QuadernoEntry) -> URL? {
        let key = previewCacheKey(for: book)
        if let url = cachedPreviewURLs[key], FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    public func loadPreview(for book: QuadernoEntry) async -> URL? {
        if let existing = cachedPreviewURL(for: book) {
            return existing
        }
        guard let client else { return nil }
        loadingPreviewID = book.entryID
        defer { loadingPreviewID = nil }

        let key = previewCacheKey(for: book)
        let destURL = previewCacheDir.appendingPathComponent("\(book.entryID)-\(book.fileRevision ?? "v1").pdf")
        do {
            try await client.downloadDocument(id: book.entryID, to: destURL)
            cachedPreviewURLs[key] = destURL
            return destURL
        } catch {
            reportError(error)
            return nil
        }
    }

    // MARK: - Helpers

    private func previewCacheKey(for book: QuadernoEntry) -> String {
        "\(book.entryID)|\(book.fileRevision ?? "")"
    }

    private func collectPDFURLs(from urls: [URL]) -> [URL] {
        var collected: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let child as URL in enumerator {
                        if child.pathExtension.lowercased() == "pdf" {
                            collected.append(child)
                        }
                    }
                }
            } else if url.pathExtension.lowercased() == "pdf" {
                collected.append(url)
            }
        }
        return collected
    }

    public func reportError(_ error: Error) {
        errorBanner = error.localizedDescription
    }

    public func showToast(_ message: String) {
        toastMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }
}
