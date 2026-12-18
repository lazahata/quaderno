import Foundation

/// URL construction helpers that handle Quaderno's IPv6 link-local scope IDs
/// and Python `quote_plus`-compatible path encoding.
public enum QuadernoURLBuilder {
    /// Formats an IPv4 address, hostname, or IPv6 address (with optional `%enX` scope ID) for inclusion in a URL.
    public static func formatHostForURL(_ rawHost: String) -> String {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            return escapeIPv6ScopeID(trimmed)
        }
        // Raw IPv6 address (contains multiple colons)
        if trimmed.filter({ $0 == ":" }).count >= 2 {
            return "[\(escapeIPv6ScopeID(trimmed))]"
        }
        return trimmed
    }

    /// Builds an HTTPS port 8443 URL (or uses an explicit port if present on an IPv4/hostname).
    public static func apiURL(host: String, defaultPort: Int = 8443, path: String) throws -> URL {
        let base = try baseURLString(scheme: "https", host: host, defaultPort: defaultPort)
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: base + normalizedPath) else {
            throw QuadernoError.invalidAddress(host)
        }
        return url
    }

    /// Builds an HTTP port 8080 registration URL.
    public static func registrationURL(host: String, port: Int = 8080, path: String) throws -> URL {
        let base = try baseURLString(scheme: "http", host: host, defaultPort: port)
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: base + normalizedPath) else {
            throw QuadernoError.invalidAddress(host)
        }
        return url
    }

    /// Encodes a string matching Python's `urllib.parse.quote_plus`:
    /// keeps ASCII unreserved characters (`A-Za-z0-9._~-`), maps spaces to `+`,
    /// and percent-encodes everything else including `/`.
    public static func quotePlus(_ string: String) -> String {
        var result = ""
        result.reserveCapacity(string.utf8.count)
        for byte in string.utf8 {
            switch byte {
            case 0x41...0x5A, // A-Z
                 0x61...0x7A, // a-z
                 0x30...0x39, // 0-9
                 0x2D,        // -
                 0x2E,        // .
                 0x5F,        // _
                 0x7E:        // ~
                result.append(Character(UnicodeScalar(byte)))
            case 0x20:        // space -> '+'
                result.append("+")
            default:
                result.append(String(format: "%%%02X", byte))
            }
        }
        return result
    }

    private static func baseURLString(scheme: String, host: String, defaultPort: Int) throws -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw QuadernoError.invalidAddress(host)
        }

        // Strip scheme if user pasted a full URL
        var cleaned = trimmed
        if cleaned.hasPrefix("https://") {
            cleaned.removeFirst("https://".count)
        } else if cleaned.hasPrefix("http://") {
            cleaned.removeFirst("http://".count)
        }
        if let slashIndex = cleaned.firstIndex(of: "/") {
            cleaned = String(cleaned[..<slashIndex])
        }

        // Check if host already specifies an explicit port (non-IPv6 `host:port` or `[ipv6]:port`)
        if cleaned.hasPrefix("[") {
            if cleaned.contains("]:") {
                return "\(scheme)://\(escapeIPv6ScopeID(cleaned))"
            }
            return "\(scheme)://\(escapeIPv6ScopeID(cleaned)):\(defaultPort)"
        }

        let colonCount = cleaned.filter { $0 == ":" }.count
        if colonCount == 1 {
            // host:port (e.g. 192.168.1.50:8443)
            return "\(scheme)://\(cleaned)"
        } else if colonCount >= 2 {
            // bare IPv6
            return "\(scheme)://[\(escapeIPv6ScopeID(cleaned))]:\(defaultPort)"
        } else {
            return "\(scheme)://\(cleaned):\(defaultPort)"
        }
    }

    private static func escapeIPv6ScopeID(_ input: String) -> String {
        // Turn `%en0` into `%25en0` without double-escaping existing `%25`
        guard let percentIndex = input.firstIndex(of: "%") else { return input }
        let after = input.index(after: percentIndex)
        if input[after...].hasPrefix("25") {
            return input
        }
        return String(input[..<percentIndex]) + "%25" + String(input[after...])
    }
}
