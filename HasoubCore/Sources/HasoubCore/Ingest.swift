import Foundation

/// Builds the `POST /ingest` request hasoub already accepts (batch body, step P2.S3):
/// `{"messages":[{"sender":..., "body":..., "date":...}, ...]}` with the `X-Auth-Token` header
/// and any extra headers the proxy needs.
public struct IngestRequest: Equatable, Sendable {
    public var url: URL
    public var headers: [String: String]
    public var body: Data

    public static func make(pairing: Pairing, batch: [CapturedMessage]) throws -> IngestRequest {
        struct Item: Encodable { let sender: String; let body: String; let date: String? }
        struct Body: Encodable { let messages: [Item] }
        let payload = Body(messages: batch.map { Item(sender: $0.sender, body: $0.body, date: $0.date) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var headers = pairing.headers
        headers["X-Auth-Token"] = pairing.token
        headers["Content-Type"] = "application/json"
        return IngestRequest(url: pairing.url, headers: headers, body: try encoder.encode(payload))
    }
}

/// What the app does with hasoub's answer.
public enum IngestOutcome: Equatable, Sendable {
    /// HTTP 200: every item is stored or invalid; clear them from the queue.
    case delivered(stored: Int, invalid: Int)
    /// Anything else: keep the queue and resend later.
    case retry(reason: String)

    /// `sent` is the number of messages in the batch. A 200 counts as delivered only when the body
    /// is hasoub's own answer for exactly that batch (`received == stored + invalid == sent`), so a
    /// captive portal or a proxy page answering 200 never empties the queue.
    public static func from(status: Int, body: Data?, sent: Int) -> IngestOutcome {
        guard status == 200 else { return .retry(reason: explain(status)) }
        struct Reply: Decodable { let received: Int; let stored: Int; let invalid: Int }
        guard let body, let reply = try? JSONDecoder().decode(Reply.self, from: body),
              reply.received == sent, reply.stored + reply.invalid == sent else {
            return .retry(reason: "The address answered, but not with hasoub's reply (a login page or a proxy?). Nothing was cleared.")
        }
        return .delivered(stored: reply.stored, invalid: reply.invalid)
    }

    static let unexpected = "Unexpected answer %@."

    /// A reason as a text to translate and its values.
    public static func translatable(_ reason: String) -> (key: String, values: [String]) {
        let parts = unexpected.components(separatedBy: "%@")
        if reason.hasPrefix(parts[0]), reason.hasSuffix(parts[1]) {
            let status = reason.dropFirst(parts[0].count).dropLast(parts[1].count)
            if !status.isEmpty && status.allSatisfy(\.isNumber) { return (unexpected, [String(status)]) }
        }
        return (reason, [])
    }

    /// Plain-language reasons, matching hasoub's Phone setup test.
    public static func explain(_ status: Int) -> String {
        switch status {
        case 0: return "No answer: no network, or the address cannot be reached."
        case 300...399: return "\(status): hasoub's address redirected elsewhere; the app never follows redirects. Pair with the final address."
        case 401: return "401: the token was refused. Pair again with a fresh code."
        case 403: return "403: refused before the token check (proxy or proxy secret). Check the extra headers."
        case 413: return "413: the batch was too large."
        case 422: return "422: hasoub did not accept the format."
        case 429: return "429: too many wrong tokens from this address. Wait and try again."
        default: return unexpected.replacingOccurrences(of: "%@", with: "\(status)")
        }
    }
}
