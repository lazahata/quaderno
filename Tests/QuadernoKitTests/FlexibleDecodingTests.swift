import Foundation
import Testing
@testable import QuadernoKit

@Suite("Flexible JSON Decoding and Folder Tree")
struct FlexibleDecodingTests {
    @Test("Decodes Quaderno string-typed entry JSON accurately")
    func decodesStringTypedEntryJSON() throws {
        let json = """
        {
          "entry_id": "fe13e1df-1cfe-4fe3-9e83-3e12e78b8a47",
          "entry_name": "Dune.pdf",
          "entry_path": "Document/SciFi/Dune.pdf",
          "entry_type": "document",
          "parent_folder_id": "folder-scifi",
          "file_revision": "a21ea4b1c368.2.0",
          "file_size": "5242880",
          "is_new": "false",
          "mime_type": "application/pdf",
          "title": "Dune",
          "author": "Frank Herbert",
          "total_page": "412",
          "current_page": "103",
          "created_date": "2024-03-10T12:00:00Z",
          "modified_date": "2024-03-12T15:30:00Z",
          "reading_date": "2024-03-13T09:15:00Z"
        }
        """

        let entry = try JSONDecoder().decode(QuadernoEntry.self, from: Data(json.utf8))
        #expect(entry.entryID == "fe13e1df-1cfe-4fe3-9e83-3e12e78b8a47")
        #expect(entry.displayTitle == "Dune")
        #expect(entry.author == "Frank Herbert")
        #expect(entry.fileSize == 5_242_880)
        #expect(entry.totalPage == 412)
        #expect(entry.currentPage == 103)
        #expect(entry.readingProgress == 0.25)
        #expect(entry.isNew == false)
        #expect(entry.isUnread == false)
        #expect(entry.parentPath == "Document/SciFi")
        #expect(entry.createdDate != nil)
        #expect(entry.modifiedDate != nil)
    }

    @Test("Decodes battery and storage JSON with string and integer fields")
    func decodesDeviceStatusJSON() throws {
        let batteryJSON = #"{"level": "87", "status": "charging", "pen": "90"}"#
        let battery = try JSONDecoder().decode(BatteryStatus.self, from: Data(batteryJSON.utf8))
        #expect(battery.level == 87)
        #expect(battery.isCharging == true)
        #expect(battery.penLevel == 90)

        let storageJSON = #"{"available": "10000000000", "capacity": "16000000000"}"#
        let storage = try JSONDecoder().decode(StorageStatus.self, from: Data(storageJSON.utf8))
        #expect(storage.availableBytes == 10_000_000_000)
        #expect(storage.capacityBytes == 16_000_000_000)
        #expect(storage.usedBytes == 6_000_000_000)
        #expect(abs(storage.usedFraction - 0.375) < 0.001)
    }

    @Test("Builds nested folder tree with document counts")
    func buildsFolderTree() {
        let entries: [QuadernoEntry] = [
            QuadernoEntry(entryID: "f1", entryName: "Books", entryPath: "Document/Books", entryType: .folder),
            QuadernoEntry(entryID: "f2", entryName: "SciFi", entryPath: "Document/Books/SciFi", entryType: .folder),
            QuadernoEntry(entryID: "d1", entryName: "Root.pdf", entryPath: "Document/Root.pdf", entryType: .document),
            QuadernoEntry(entryID: "d2", entryName: "Dune.pdf", entryPath: "Document/Books/SciFi/Dune.pdf", entryType: .document),
            QuadernoEntry(entryID: "d3", entryName: "Foundation.pdf", entryPath: "Document/Books/SciFi/Foundation.pdf", entryType: .document),
        ]

        let root = FolderNode.buildTree(from: entries)
        #expect(root.path == "Document")
        #expect(root.documentCount == 1)
        #expect(root.children.count == 1)
        #expect(root.children[0].path == "Document/Books")
        #expect(root.children[0].children.count == 1)
        #expect(root.children[0].children[0].path == "Document/Books/SciFi")
        #expect(root.children[0].children[0].documentCount == 2)
    }

    @Test("URL builder handles IPv6 link-local scope IDs and quotePlus")
    func urlBuilderFormatting() throws {
        let ipv6URL = try QuadernoURLBuilder.apiURL(host: "fe80::1234%en5", path: "/documents2")
        #expect(ipv6URL.absoluteString == "https://[fe80::1234%25en5]:8443/documents2")

        let encoded = QuadernoURLBuilder.quotePlus("Document/My Books/Paper 1.pdf")
        #expect(encoded == "Document%2FMy+Books%2FPaper+1.pdf")
    }
}
