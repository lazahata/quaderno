import Foundation

/// Typed errors surfaced by `QuadernoKit`.
public enum QuadernoError: LocalizedError, Sendable, Equatable {
    case invalidAddress(String)
    case cryptoError(String)
    case registrationFailed(String)
    case authenticationFailed(String)
    case notAuthenticated
    case objectNotFound(String)
    case httpError(statusCode: Int, message: String)
    case networkError(String)
    case decodingError(String)
    case keychainError(String)
    case invalidFile(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress(let addr):
            return "Invalid device address: \(addr)"
        case .cryptoError(let msg):
            return "Cryptography error: \(msg)"
        case .registrationFailed(let msg):
            return "Pairing failed: \(msg)"
        case .authenticationFailed(let msg):
            return "Authentication failed: \(msg)"
        case .notAuthenticated:
            return "Not connected to Quaderno. Please connect or pair the device first."
        case .objectNotFound(let path):
            return "Item not found on Quaderno: \(path)"
        case .httpError(let code, let message):
            if message.isEmpty {
                return "Device returned HTTP \(code)"
            }
            return "Device error (HTTP \(code)): \(message)"
        case .networkError(let msg):
            return "Network error: \(msg)"
        case .decodingError(let msg):
            return "Unexpected device response: \(msg)"
        case .keychainError(let msg):
            return "Keychain error: \(msg)"
        case .invalidFile(let msg):
            return "Invalid file: \(msg)"
        }
    }
}
