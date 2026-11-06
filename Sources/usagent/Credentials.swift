import Foundation
import Security

struct ClaudeCredentials {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
}

enum CredentialsError: Error {
    case notFound
    case malformed
}

/// Claude Code stores its OAuth token in the macOS Keychain (service
/// "Claude Code-credentials"), not in ~/.claude/.credentials.json — that
/// path is the Linux/Windows location.
enum CredentialsStore {
    private static let service = "Claude Code-credentials"
    private static let securityTool = "/usr/bin/security"

    /// Runs /usr/bin/security instead of calling SecItem* directly. The item
    /// is created (and rewritten on every CLI token refresh) by Claude Code
    /// via this same Apple-signed tool, so it's already in the item's ACL.
    /// usagent itself is ad-hoc signed, so its code identity changes on every
    /// build and macOS kept re-asking for the login password.
    private static func runSecurity(_ args: [String]) -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: securityTool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return (-1, Data())
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    private static func readBlob() -> Data? {
        let result = runSecurity(["find-generic-password", "-s", service, "-w"])
        guard result.status == 0 else { return nil }
        let text = String(decoding: result.output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.data(using: .utf8)
    }

    private static func accountName() -> String {
        let result = runSecurity(["find-generic-password", "-s", service])
        let text = String(decoding: result.output, as: UTF8.self)
        for line in text.split(separator: "\n") where line.contains("\"acct\"<blob>=\"") {
            if let first = line.firstIndex(of: "="),
               let open = line[first...].firstIndex(of: "\""),
               let close = line[line.index(after: open)...].lastIndex(of: "\"") {
                return String(line[line.index(after: open)..<close])
            }
        }
        return NSUserName()
    }

    static func read() -> Result<ClaudeCredentials, CredentialsError> {
        guard let data = readBlob() else {
            return .failure(.notFound)
        }

        struct Payload: Decodable {
            struct OAuth: Decodable {
                let accessToken: String
                let refreshToken: String
                let expiresAt: Double
            }
            let claudeAiOauth: OAuth
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return .failure(.malformed)
        }

        let expiresAt = Date(timeIntervalSince1970: payload.claudeAiOauth.expiresAt / 1000)
        return .success(ClaudeCredentials(
            accessToken: payload.claudeAiOauth.accessToken,
            refreshToken: payload.claudeAiOauth.refreshToken,
            expiresAt: expiresAt
        ))
    }

    /// Patches accessToken/refreshToken/expiresAt in place, leaving every
    /// other field in the Keychain blob (scopes, subscriptionType, ...)
    /// untouched — this is a partial update, not a replacement, so it stays
    /// compatible with whatever the CLI itself expects to find there.
    @discardableResult
    static func write(accessToken: String, refreshToken: String, expiresAt: Date) -> Bool {
        guard let data = readBlob(),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var oauth = root["claudeAiOauth"] as? [String: Any] else {
            return false
        }

        oauth["accessToken"] = accessToken
        oauth["refreshToken"] = refreshToken
        oauth["expiresAt"] = expiresAt.timeIntervalSince1970 * 1000
        root["claudeAiOauth"] = oauth

        guard let newData = try? JSONSerialization.data(withJSONObject: root),
              let json = String(data: newData, encoding: .utf8) else {
            return false
        }

        // -U updates the existing item in place, preserving its ACL.
        return runSecurity([
            "add-generic-password", "-U",
            "-s", service,
            "-a", accountName(),
            "-w", json
        ]).status == 0
    }
}
