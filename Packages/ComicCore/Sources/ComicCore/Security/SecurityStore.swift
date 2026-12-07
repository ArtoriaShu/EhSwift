import Foundation
import Security

// MARK: - Credential Store Protocol

public enum CredentialStoreError: Error, Sendable, Equatable {
    case encodingFailed
    case keychainStatus(OSStatus)
}

public protocol CredentialStoreProtocol: Sendable {
    func saveToken(_ token: String, forAccount account: String) async throws
    func loadToken(forAccount account: String) async throws -> String?
    func deleteToken(forAccount account: String) async throws
    func deleteAllTokens() async throws
}

// MARK: - iOS / macOS Keychain Credential Store

public actor KeychainCredentialStore: CredentialStoreProtocol {
    private let service: String

    public init(service: String = "com.personal.ios-comic-client.session") {
        self.service = service
    }

    public func saveToken(_ token: String, forAccount account: String) async throws {
        guard let data = token.data(using: .utf8) else {
            throw CredentialStoreError.encodingFailed
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        // Prefer updating in place so macOS login keychain ACLs are preserved across writes.
        var updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]
        #if os(iOS)
        updateAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw CredentialStoreError.keychainStatus(updateStatus)
        }

        var addQuery = query
        addQuery[kSecValueData as String] = data
        #if os(iOS)
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CredentialStoreError.keychainStatus(status)
        }
    }

    public func loadToken(forAccount account: String) async throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw CredentialStoreError.keychainStatus(status)
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteToken(forAccount account: String) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychainStatus(status)
        }
    }

    public func deleteAllTokens() async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychainStatus(status)
        }
    }
}

// MARK: - In-Memory Credential Store (Deterministic Unit Tests)

public actor InMemoryCredentialStore: CredentialStoreProtocol {
    private var tokens: [String: String] = [:]

    public init() {}

    public func saveToken(_ token: String, forAccount account: String) async throws {
        tokens[account] = token
    }

    public func loadToken(forAccount account: String) async throws -> String? {
        tokens[account]
    }

    public func deleteToken(forAccount account: String) async throws {
        tokens.removeValue(forKey: account)
    }

    public func deleteAllTokens() async throws {
        tokens.removeAll()
    }
}

// MARK: - Mandatory Log Redactor (Zero Secret Leakage)

public enum LogRedactor {
    private static let secretKeys =
        "ipb_pass_hash|ipb_member_id|igneous|apikey|api_key|apiuid|api_uid|passHash|memberID|sk|star|cf_clearance|password|passwd|token|secret|authorization|cookie"

    // Order matters:
    // 1. Structured JSON quoted key/value pairs (string or number)
    // 2. Authorization Bearer/Basic headers
    // 3. Full Cookie / Set-Cookie header lines
    // 4. Generic key=value / key: value pairs (URL query, form data, logs)
    // 5. Email addresses
    private static let patterns: [String] = [
        "(?i)(\"(?:" + secretKeys + ")\"\\s*:\\s*)(?:\"[^\"\\\\]*(?:\\\\.[^\"\\\\]*)*\"|\\d+)",
        "(?i)(authorization\\s*[:=]\\s*)(?:Bearer|Basic)\\s+[A-Za-z0-9._~+/=-]+",
        "(?i)(Bearer|Basic)\\s+[A-Za-z0-9._~+/=-]+",
        "(?i)((?:set-)?cookie\\s*:\\s*)[^\\r\\n]+",
        "(?i)((?:" + secretKeys + ")\\s*[:=]\\s*)(?:\"[^\"]*\"|'[^']*'|[^\\s;,&\"'}\\]]+)",
        "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
    ]

    public static func redact(_ input: String) -> String {
        var sanitized = input
        for (idx, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(sanitized.startIndex..., in: sanitized)
            switch idx {
            case 0:
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "$1\"[REDACTED]\"")
            case 1, 3, 4:
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "$1[REDACTED]")
            default:
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "[REDACTED]")
            }
        }
        return sanitized
    }
}

// MARK: - Bounded Auto-Redacted Diagnostic Log Buffer

public actor DiagnosticLogBuffer {
    public static let shared = DiagnosticLogBuffer()

    private var lines: [String] = []
    private let maxLines: Int = 300

    public init() {}

    public func record(category: String, message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let safe = LogRedactor.redact(message)
        lines.append("[\(stamp)] [\(category)] \(safe)")
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
    }

    public func exportText() -> String {
        if lines.isEmpty {
            return "ios-comic-client diagnostic log (empty — zero secrets recorded)."
        }
        return lines.joined(separator: "\n")
    }

    public func clear() {
        lines.removeAll()
    }
}
