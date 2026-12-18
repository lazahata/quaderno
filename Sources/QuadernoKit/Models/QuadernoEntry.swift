import Foundation

/// A document (book/PDF) or folder entry stored on the Quaderno A4 Gen 1.
public struct QuadernoEntry: Identifiable, Codable, Sendable, Hashable {
    public enum EntryType: String, Codable, Sendable, Hashable {
        case document
        case folder
    }

    public let entryID: String
    public let entryName: String
    public let entryPath: String
    public let entryType: EntryType
    public let parentFolderID: String?
    public let title: String?
    public let author: String?
    public let mimeType: String?
    public let fileRevision: String?
    public let fileSize: Int64?
    public let totalPage: Int?
    public let currentPage: Int?
    public let isNew: Bool
    public let createdDate: Date?
    public let modifiedDate: Date?
    public let readingDate: Date?

    public var id: String { entryID }
    public var isFolder: Bool { entryType == .folder }
    public var isDocument: Bool { entryType == .document }

    /// Display title preferring PDF metadata title (unless `"untitled"` / empty), falling back to filename without `.pdf`.
    public var displayTitle: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           title.lowercased() != "untitled" {
            return title
        }
        if entryName.lowercased().hasSuffix(".pdf") {
            return String(entryName.dropLast(4))
        }
        return entryName
    }

    /// Parent path (e.g. `"Document/Books"` for `"Document/Books/Dune.pdf"`).
    public var parentPath: String {
        let components = entryPath.split(separator: "/")
        guard components.count > 1 else { return "" }
        return components.dropLast().joined(separator: "/")
    }

    /// Reading progress ratio in `0.0 ... 1.0`, if page counts are available.
    public var readingProgress: Double? {
        guard let total = totalPage, total > 0, let current = currentPage, current > 0 else {
            return nil
        }
        return min(max(Double(current) / Double(total), 0.0), 1.0)
    }

    public var isUnread: Bool {
        if isNew { return true }
        if readingDate == nil && (currentPage ?? 0) <= 1 { return true }
        return false
    }

    public init(
        entryID: String,
        entryName: String,
        entryPath: String,
        entryType: EntryType,
        parentFolderID: String? = nil,
        title: String? = nil,
        author: String? = nil,
        mimeType: String? = nil,
        fileRevision: String? = nil,
        fileSize: Int64? = nil,
        totalPage: Int? = nil,
        currentPage: Int? = nil,
        isNew: Bool = false,
        createdDate: Date? = nil,
        modifiedDate: Date? = nil,
        readingDate: Date? = nil
    ) {
        self.entryID = entryID
        self.entryName = entryName
        self.entryPath = entryPath
        self.entryType = entryType
        self.parentFolderID = parentFolderID
        self.title = title
        self.author = author
        self.mimeType = mimeType
        self.fileRevision = fileRevision
        self.fileSize = fileSize
        self.totalPage = totalPage
        self.currentPage = currentPage
        self.isNew = isNew
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
        self.readingDate = readingDate
    }

    private enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case entryName = "entry_name"
        case entryPath = "entry_path"
        case entryType = "entry_type"
        case parentFolderID = "parent_folder_id"
        case title
        case author
        case mimeType = "mime_type"
        case fileRevision = "file_revision"
        case fileSize = "file_size"
        case totalPage = "total_page"
        case currentPage = "current_page"
        case isNew = "is_new"
        case createdDate = "created_date"
        case modifiedDate = "modified_date"
        case readingDate = "reading_date"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.entryID = try c.decode(String.self, forKey: .entryID)
        self.entryPath = try c.decode(String.self, forKey: .entryPath)
        self.entryName = try c.decodeIfPresent(String.self, forKey: .entryName)
            ?? String(entryPath.split(separator: "/").last ?? Substring(entryPath))
        self.entryType = try c.decode(EntryType.self, forKey: .entryType)
        self.parentFolderID = try c.decodeIfPresent(String.self, forKey: .parentFolderID)
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.author = try c.decodeIfPresent(String.self, forKey: .author)
        self.mimeType = try c.decodeIfPresent(String.self, forKey: .mimeType)
        self.fileRevision = try c.decodeIfPresent(String.self, forKey: .fileRevision)
        self.fileSize = try c.decodeIfPresent(FlexibleInt64.self, forKey: .fileSize)?.value
        self.totalPage = try c.decodeIfPresent(FlexibleInt.self, forKey: .totalPage)?.value
        self.currentPage = try c.decodeIfPresent(FlexibleInt.self, forKey: .currentPage)?.value
        self.isNew = try c.decodeIfPresent(FlexibleBool.self, forKey: .isNew)?.value ?? false
        self.createdDate = QuadernoDateParser.parse(try c.decodeIfPresent(String.self, forKey: .createdDate))
        self.modifiedDate = QuadernoDateParser.parse(try c.decodeIfPresent(String.self, forKey: .modifiedDate))
        self.readingDate = QuadernoDateParser.parse(try c.decodeIfPresent(String.self, forKey: .readingDate))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(entryID, forKey: .entryID)
        try c.encode(entryName, forKey: .entryName)
        try c.encode(entryPath, forKey: .entryPath)
        try c.encode(entryType, forKey: .entryType)
        try c.encodeIfPresent(parentFolderID, forKey: .parentFolderID)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(mimeType, forKey: .mimeType)
        try c.encodeIfPresent(fileRevision, forKey: .fileRevision)
        try c.encodeIfPresent(fileSize, forKey: .fileSize)
        try c.encodeIfPresent(totalPage, forKey: .totalPage)
        try c.encodeIfPresent(currentPage, forKey: .currentPage)
        try c.encode(isNew, forKey: .isNew)
        try c.encodeIfPresent(createdDate.map(QuadernoDateParser.formatUTC), forKey: .createdDate)
        try c.encodeIfPresent(modifiedDate.map(QuadernoDateParser.formatUTC), forKey: .modifiedDate)
        try c.encodeIfPresent(readingDate.map(QuadernoDateParser.formatUTC), forKey: .readingDate)
    }
}

/// Hierarchical folder representation for the macOS sidebar outline view.
public struct FolderNode: Identifiable, Sendable, Hashable {
    public let id: String          // entryPath (e.g. "Document" or "Document/SciFi")
    public let entryID: String?    // Device folder ID if known
    public let name: String
    public let path: String
    public var children: [FolderNode]
    public var documentCount: Int

    public var optionalChildren: [FolderNode]? {
        children.isEmpty ? nil : children
    }

    public init(
        entryID: String?,
        name: String,
        path: String,
        children: [FolderNode] = [],
        documentCount: Int = 0
    ) {
        self.id = path
        self.entryID = entryID
        self.name = name
        self.path = path
        self.children = children
        self.documentCount = documentCount
    }

    /// Builds a sorted folder tree rooted at `"Document"` from a flat list of entries.
    public static func buildTree(from entries: [QuadernoEntry], rootPath: String = "Document") -> FolderNode {
        var folderByPath: [String: QuadernoEntry] = [:]
        var docCounts: [String: Int] = [:]
        var allPaths: Set<String> = [rootPath]

        for entry in entries {
            let normalized = entry.entryPath
            guard normalized == rootPath || normalized.hasPrefix(rootPath + "/") else { continue }
            if entry.isFolder {
                folderByPath[normalized] = entry
                allPaths.insert(normalized)
                // Also ensure intermediate ancestor paths exist
                var ancestor = entry.parentPath
                while !ancestor.isEmpty && (ancestor == rootPath || ancestor.hasPrefix(rootPath + "/")) {
                    allPaths.insert(ancestor)
                    ancestor = ancestor.split(separator: "/").dropLast().joined(separator: "/")
                }
            } else {
                let parent = entry.parentPath.isEmpty ? rootPath : entry.parentPath
                docCounts[parent, default: 0] += 1
                var ancestor = parent
                while !ancestor.isEmpty && (ancestor == rootPath || ancestor.hasPrefix(rootPath + "/")) {
                    allPaths.insert(ancestor)
                    ancestor = ancestor.split(separator: "/").dropLast().joined(separator: "/")
                }
            }
        }

        var childrenByParent: [String: [String]] = [:]
        for path in allPaths where path != rootPath {
            let parent = path.split(separator: "/").dropLast().joined(separator: "/")
            childrenByParent[parent, default: []].append(path)
        }

        func makeNode(for path: String) -> FolderNode {
            let entry = folderByPath[path]
            let name = path == rootPath
                ? "Document"
                : (entry?.entryName ?? String(path.split(separator: "/").last ?? Substring(path)))
            let childPaths = (childrenByParent[path] ?? []).sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            let childNodes = childPaths.map(makeNode(for:))
            return FolderNode(
                entryID: entry?.entryID,
                name: name,
                path: path,
                children: childNodes,
                documentCount: docCounts[path, default: 0]
            )
        }

        return makeNode(for: rootPath)
    }
}
