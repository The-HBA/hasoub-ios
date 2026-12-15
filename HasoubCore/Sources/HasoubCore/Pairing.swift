import Foundation

/// What the phone needs to reach hasoub. Today hasoub shows it as the pairing QR code v1 in
/// Settings > Phone setup: `{"v":1,"url":"https://.../ingest","token":"...","headers":{...}}`.
/// The token and headers are secrets: the app keeps them only in the Keychain.
public struct Pairing: Codable, Equatable, Sendable {
    public var url: URL
    public var token: String
    public var headers: [String: String]

    public init(url: URL, token: String, headers: [String: String] = [:]) {
        self.url = url
        self.token = token
        self.headers = headers
    }

    /// The host shown on the status screen (never the token).
    public var host: String { url.host ?? url.absoluteString }
}

public enum PairingError: Error, Equatable, CustomStringConvertible {
    case notJSON
    case unsupportedVersion(Int)
    case missingField(String)
    case badURL
    case insecureURL
    case reservedHeader(String)
    case badHeader(String)
    case notIngestPath

    public var description: String {
        switch self {
        case .notJSON: return "This is not a hasoub pairing code."
        case .unsupportedVersion(let v): return "Pairing code version \(v) is not supported by this app. Update the app."
        case .missingField(let f): return "The pairing code has no \(f)."
        case .badURL: return "The address in the pairing code is not valid."
        case .insecureURL: return "The address must start with https:// (plain http is allowed only for a local network address)."
        case .reservedHeader(let h): return "The pairing code sets the header \(h), which the app sets itself."
        case .badHeader(let h): return "The header \(h) in the pairing code has no text value."
        case .notIngestPath: return "The address must be hasoub's ingest address, ending in /ingest."
        }
    }
}

public enum PairingParser {
    /// Headers the app sets itself; a pairing code may not override them.
    static let reserved: Set<String> = ["x-auth-token", "content-type", "content-length", "host"]

    /// Parses the text of a hasoub pairing QR code (version 1).
    public static func parse(_ text: String) throws -> Pairing {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { throw PairingError.notJSON }
        guard let v = dict["v"] as? Int else { throw PairingError.missingField("version") }
        guard v == 1 else { throw PairingError.unsupportedVersion(v) }
        guard let urlText = dict["url"] as? String, !urlText.isEmpty else { throw PairingError.missingField("address") }
        guard let url = URL(string: urlText), let scheme = url.scheme?.lowercased(), url.host != nil else {
            throw PairingError.badURL
        }
        if url.user != nil || url.password != nil { throw PairingError.badURL }
        if url.query != nil || url.fragment != nil { throw PairingError.badURL }
        if !url.path.hasSuffix("/ingest") { throw PairingError.notIngestPath }
        if scheme == "http" {
            guard isLocal(url.host ?? "") else { throw PairingError.insecureURL }
        } else if scheme != "https" {
            throw PairingError.badURL
        }
        guard let token = dict["token"] as? String, !token.isEmpty else { throw PairingError.missingField("token") }
        var headers: [String: String] = [:]
        if let raw = dict["headers"] as? [String: Any] {
            for (name, value) in raw {
                guard let value = value as? String else { throw PairingError.badHeader(name) }
                if name.isEmpty || name.contains(where: { $0 == ":" || $0.isWhitespace || $0.isNewline }) || value.contains(where: \.isNewline) {
                    throw PairingError.badHeader(name)
                }
                if reserved.contains(name.lowercased()) { throw PairingError.reservedHeader(name) }
                headers[name] = value
            }
        }
        return Pairing(url: url, token: token, headers: headers)
    }

    /// Private and local addresses, where plain http is acceptable on a home network.
    static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") { return true }
        // Exactly four plain decimal parts, each 0...255, no signs or leading zeros:
        // "10.0.0.1.evil.com" or "1.2.3.4.5" are names, not private addresses.
        let raw = h.split(separator: ".", omittingEmptySubsequences: false)
        guard raw.count == 4 else { return false }
        var parts: [Int] = []
        for r in raw {
            guard !r.isEmpty, r.count <= 3, r.allSatisfy({ $0.isASCII && $0.isNumber }),
                  r == "0" || !r.hasPrefix("0"), let n = Int(r), n <= 255 else { return false }
            parts.append(n)
        }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168): return true
        case (172, let b) where (16...31).contains(b): return true
        case (100, let b) where (64...127).contains(b): return true  // CGNAT range used by VPNs
        default: return false
        }
    }
}
