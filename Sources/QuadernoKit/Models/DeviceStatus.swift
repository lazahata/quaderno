import Foundation

/// Unauthenticated device metadata returned by `GET http://<host>:8080/register/information`.
public struct DeviceRegistrationInfo: Codable, Sendable, Equatable {
    public let serialNumber: String?
    public let modelName: String?
    public let macAddress: String?

    private enum CodingKeys: String, CodingKey {
        case serialNumber = "serial_number"
        case modelName = "model_name"
        case macAddress = "mac_address"
    }

    public init(serialNumber: String? = nil, modelName: String? = nil, macAddress: String? = nil) {
        self.serialNumber = serialNumber
        self.modelName = modelName
        self.macAddress = macAddress
    }
}

/// Battery status returned by `GET /system/status/battery`.
public struct BatteryStatus: Codable, Sendable, Equatable {
    public let level: Int
    public let isCharging: Bool
    public let status: String?
    public let health: String?
    public let penLevel: Int?

    private enum CodingKeys: String, CodingKey {
        case level
        case charging
        case status
        case health
        case pen
    }

    public init(
        level: Int,
        isCharging: Bool,
        status: String? = nil,
        health: String? = nil,
        penLevel: Int? = nil
    ) {
        self.level = level
        self.isCharging = isCharging
        self.status = status
        self.health = health
        self.penLevel = penLevel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.level = try c.decodeIfPresent(FlexibleInt.self, forKey: .level)?.value ?? 0
        self.status = try c.decodeIfPresent(String.self, forKey: .status)
        self.health = try c.decodeIfPresent(String.self, forKey: .health)
        self.penLevel = try c.decodeIfPresent(FlexibleInt.self, forKey: .pen)?.value

        if let explicitCharging = try c.decodeIfPresent(FlexibleBool.self, forKey: .charging)?.value {
            self.isCharging = explicitCharging
        } else if let status {
            self.isCharging = status.lowercased() == "charging"
        } else {
            self.isCharging = false
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(level, forKey: .level)
        try c.encode(isCharging, forKey: .charging)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(health, forKey: .health)
        try c.encodeIfPresent(penLevel, forKey: .pen)
    }
}

/// Storage status returned by `GET /system/status/storage`.
public struct StorageStatus: Codable, Sendable, Equatable {
    public let availableBytes: Int64
    public let capacityBytes: Int64

    public var usedBytes: Int64 {
        max(0, capacityBytes - availableBytes)
    }

    public var usedFraction: Double {
        guard capacityBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(capacityBytes), 0.0), 1.0)
    }

    private enum CodingKeys: String, CodingKey {
        case available
        case capacity
    }

    public init(availableBytes: Int64, capacityBytes: Int64) {
        self.availableBytes = availableBytes
        self.capacityBytes = capacityBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.availableBytes = try c.decodeIfPresent(FlexibleInt64.self, forKey: .available)?.value ?? 0
        self.capacityBytes = try c.decodeIfPresent(FlexibleInt64.self, forKey: .capacity)?.value ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(availableBytes, forKey: .available)
        try c.encode(capacityBytes, forKey: .capacity)
    }
}

/// Aggregated device telemetry shown in the sidebar & inspector.
public struct DeviceStatusSnapshot: Sendable, Equatable {
    public let battery: BatteryStatus
    public let storage: StorageStatus
    public let firmwareVersion: String?
    public let owner: String?
    public let macAddress: String?

    public init(
        battery: BatteryStatus,
        storage: StorageStatus,
        firmwareVersion: String? = nil,
        owner: String? = nil,
        macAddress: String? = nil
    ) {
        self.battery = battery
        self.storage = storage
        self.firmwareVersion = firmwareVersion
        self.owner = owner
        self.macAddress = macAddress
    }
}
