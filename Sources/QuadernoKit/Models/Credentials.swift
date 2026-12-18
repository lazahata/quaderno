import Foundation

/// Stored pairing credentials for a Quaderno A4 Gen 1 device.
public struct QuadernoCredentials: Identifiable, Codable, Sendable, Equatable {
    public let id: String               // Stable local identifier (serialNumber or clientID)
    public var displayName: String
    public var lastKnownAddress: String
    public var serialNumber: String?
    public var modelName: String?
    public let clientID: String
    public let privateKeyPEM: String
    public let caCertificatePEM: String? // Present for newly paired devices; optional for imported dpt-rp1-py creds
    public var createdAt: Date

    public init(
        id: String? = nil,
        displayName: String,
        lastKnownAddress: String,
        serialNumber: String? = nil,
        modelName: String? = nil,
        clientID: String,
        privateKeyPEM: String,
        caCertificatePEM: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id ?? serialNumber ?? clientID
        self.displayName = displayName
        self.lastKnownAddress = lastKnownAddress
        self.serialNumber = serialNumber
        self.modelName = modelName
        self.clientID = clientID
        self.privateKeyPEM = privateKeyPEM
        self.caCertificatePEM = caCertificatePEM
        self.createdAt = createdAt
    }
}
