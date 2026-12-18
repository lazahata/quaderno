import Foundation
import Testing
@testable import QuadernoKit

@Suite("CredentialStore Keychain Persistence")
struct CredentialStoreTests {
    @Test("Saves, loads multiple devices sorted by creation date, updates, and deletes")
    func roundTripMultipleCredentials() throws {
        let store = CredentialStore(serviceName: "com.quaderno.manager.tests.\(UUID().uuidString)")
        let older = QuadernoCredentials(
            id: "serial-1",
            displayName: "Quaderno Office",
            lastKnownAddress: "192.168.1.10",
            serialNumber: "serial-1",
            modelName: "FMV-DPP03",
            clientID: "client-1",
            privateKeyPEM: "-----BEGIN RSA PRIVATE KEY-----\nTEST1\n-----END RSA PRIVATE KEY-----",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let newer = QuadernoCredentials(
            id: "serial-2",
            displayName: "Quaderno Home",
            lastKnownAddress: "digitalpaper.local",
            serialNumber: "serial-2",
            modelName: "FMV-DPP03",
            clientID: "client-2",
            privateKeyPEM: "-----BEGIN RSA PRIVATE KEY-----\nTEST2\n-----END RSA PRIVATE KEY-----",
            createdAt: Date(timeIntervalSince1970: 1_700_001_000)
        )

        defer {
            try? store.delete(id: older.id)
            try? store.delete(id: newer.id)
        }

        #expect(try store.loadAll().isEmpty)

        try store.save(older)
        let singleLoaded = try store.loadAll()
        #expect(singleLoaded == [older])

        try store.save(newer)
        let bothLoaded = try store.loadAll()
        #expect(bothLoaded == [newer, older])

        var updatedOlder = older
        updatedOlder.lastKnownAddress = "192.168.1.99"
        updatedOlder.displayName = "Quaderno Renamed"
        try store.save(updatedOlder)

        let afterUpdate = try store.loadAll()
        #expect(afterUpdate == [newer, updatedOlder])

        try store.delete(id: newer.id)
        #expect(try store.loadAll() == [updatedOlder])

        try store.delete(id: older.id)
        try store.delete(id: "non-existent")
        #expect(try store.loadAll().isEmpty)
    }
}
